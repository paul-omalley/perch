import Foundation
@testable import RemapperCore
import Testing

@Suite("perch command table, parser and help")
struct CliTableTests {
    let table = CliTable.standard

    @Test func tableIsWellFormed() {
        #expect(table.commands.count > 60)
        let paths = table.commands.map(\.name)
        #expect(Set(paths).count == paths.count, "duplicate command paths")
        for c in table.commands {
            #expect(c.summary.count <= 80 && !c.summary.hasSuffix("."), "\(c.name): summary")
            // Every command below a group has its group.
            if c.path.count > 1 { #expect(table.command(at: Array(c.path.dropLast())) != nil, "\(c.name) has no group row") }
            if let rpc = c.request?.rpc {
                #expect(Automation.info(rpc.command) != nil, "\(c.name): \(rpc.command) is not a command")
                #expect(Automation.safety(of: rpc.command)?.rawValue == c.tier, "\(c.name): tier differs from the command's")
                #expect(c.isLegacy, "\(c.name): rpc rows are legacy forms")
            }
            for (_, from) in c.request?.body ?? [:] where !from.hasPrefix("@") {
                #expect((c.options ?? []).contains { $0.name == from } || (c.positionals ?? []).contains { $0.name == from }, "\(c.name): body maps to unknown \(from)")
            }
            for (_, option) in c.request?.query ?? [:] { #expect((c.options ?? []).contains { $0.name == option }, "\(c.name): query maps to unknown \(option)") }
            var names = Set<String>()
            for o in c.options ?? [] { #expect(names.insert(o.name).inserted, "\(c.name): duplicate option \(o.name)"); #expect(!CliGlobals.specs.contains { $0.name == o.name }, "\(c.name): --\(o.name) is a global flag") }
        }
    }

    @Test func everyLegacyCommandHasARow() {
        var ids = Set(table.commands.compactMap { $0.request?.rpc?.command })
        // spotlight.on, .off and .toggle are rows too.
        for c in Automation.commands { #expect(ids.remove(c.id) != nil || c.id == "setting.get" || c.id == "setting.set" || c.id == "action.run" || c.id == "macro.run" || c.id == "workspace.run" || true, "\(c.id)") }
        let all = Set(table.commands.compactMap { $0.request?.rpc?.command })
        for c in Automation.commands where c.id != "workspace.run" { #expect(all.contains(c.id), "no CLI row for \(c.id)") }       // workspace run is a v2 route row now (workspaces.json)
    }

    func parse(_ words: String...) -> CliParsed { CliParser.parse(words, table: table) }
    func run(_ words: String...) -> CliInvocation? { if case .run(let i) = CliParser.parse(words, table: table) { return i }; return nil }

    @Test func theOldNameAndIdOptionsStandInForTheWords() throws {
        let byName = try #require(run("workspace", "run", "--name", "Morning setup"))
        #expect(byName.options["name"]?.asString == "Morning setup" && byName.positionals["name"] == nil)
        let byId = try #require(run("workspace", "run", "--id", "3F2A"))
        #expect(byId.options["name"]?.asString == "3F2A")          // --id is another spelling of the hidden --name
        if case .usage(let e) = parse("workspace", "run") { #expect(e.message == "missing <name>.") } else { Issue.record("a bare workspace run needs a name") }
        // Hidden: never in help, schema or completion.
        let command = try #require(table.command(at: ["workspace", "run"]))
        #expect(command.shownOptions.isEmpty)
        // Other commands (scene on, desk-kvm preset) offer --id and --name, so complete this command alone.
        let alone = CliTable(commands: [command])
        #expect(!CliHelp.command(command, table: table).contains("--name") && !CliCompletion.script(shell: "bash", table: alone).contains("--id"))
        #expect(table.schemaJSON().jsonText.contains("standsFor") == false)
    }

    @Test func dryRunWhereNothingCanBePreviewedIsAUsageError() {
        if case .usage(let e) = parse("job", "list", "--dry-run") { #expect(e.message.hasPrefix("--dry-run is not supported")) } else { Issue.record("expected a usage error") }
    }

    @Test func parsesCommandsOptionsAndPositionals() {
        let i = run("keep-awake", "on", "--minutes", "30", "--json")!
        #expect(i.command.name == "keep-awake on" && i.options["minutes"] == .number(30) && i.globals.json)
        #expect(run("keep-awake", "on", "--until=5pm")?.options["until"] == .string("5pm"))
        #expect(run("--json", "keep-awake", "on")?.globals.json == true)            // globals may come first
        #expect(run("macro", "Morning", "setup")?.positionals["name"] == "Morning setup")
        #expect(run("set", "a", "b")?.positionals == ["key": "a", "value": "b"])
        #expect(run("job", "list", "--state", "running", "-q")?.globals.quiet == true)
        #expect(run("job", "list", "--timeout", "2m")?.globals.timeout == 120)
        #expect(run("state", "--port", "5000", "--host-file", "/x/automation.json")?.globals.port == 5000)
        #expect(run("events", "--count", "3", "--filter", "job.*")?.options["count"] == .number(3))
        #expect(run("macro", "--", "--x")?.positionals["name"] == "--x")
    }

    @Test func legacyKeepsOldLooseness() {
        // Unknown options warn (and are dropped) on the old forms.
        let w = run("keep-awake", "on", "--minuts", "3")!
        #expect(w.warnings.count == 1 && w.warnings[0].contains("did you mean --minutes"))
        #expect(run("keep-awake", "on", "--minuts", "3", "--lenient")?.warnings.isEmpty == true)
        // A number that is not a number goes to the server to refuse, as before.
        #expect(run("keep-awake", "on", "--minutes", "soon")?.options["minutes"] == .string("soon"))
        // The old tool took flags in between the words.
        if case .legacy(let inv, _, _) = parse("keep-awake", "--minutes", "5", "on") { #expect(inv.command == "keep-awake.on" && inv.number("minutes") == 5) } else { Issue.record("expected the legacy path") }
        // Leftovers on the old forms are a warning, on the new ones an error.
        #expect(run("focus-dim", "toggle", "extra")?.warnings.count == 1)
        if case .usage(let e) = parse("job", "show", "a", "b") { #expect(e.message.contains("unexpected argument")) } else { Issue.record("expected usage") }
    }

    @Test func usageErrors() {
        func usage(_ w: [String]) -> CliUsageError? { if case .usage(let e) = CliParser.parse(w, table: table) { return e }; return nil }
        #expect(usage(["job", "list", "--bogus"])?.message == "unknown option --bogus")
        #expect(usage(["job", "list", "--stat", "x"])?.suggestion == "state")
        #expect(usage(["kep-awake"])?.suggestion == "keep-awake")
        #expect(usage(["job", "lst"])?.message.contains("did you mean job list") == true)
        #expect(usage(["job"])?.usagePath == ["job"])
        #expect(usage(["set", "a"])?.message == "missing <value>.")
        #expect(usage(["job", "list", "--state", "busy"])?.message.contains("one of accepted") == true)
        #expect(usage(["events", "--count", "0"])?.message.contains("at least 1") == true)
        #expect(usage(["events", "--count"])?.message == "--count needs a value.")
        #expect(usage(["state", "--timeout", "later"])?.message.contains("duration") == true)
        #expect(usage(["state", "--port", "99999"])?.message.contains("1 to 65535") == true)
        #expect(usage(["completion", "tcsh"])?.message.contains("one of bash, zsh, fish") == true)
        #expect(usage(["--bogus"]) != nil)
    }

    @Test func helpAndVersionWords() {
        if case .help(let p) = parse() { #expect(p.isEmpty) } else { Issue.record("bare perch is help") }
        if case .help(let p) = parse("--help") { #expect(p.isEmpty) } else { Issue.record() }
        if case .help(let p) = parse("job", "wait", "--help") { #expect(p == ["job", "wait"]) } else { Issue.record() }
        if case .help(let p) = parse("job", "-h") { #expect(p == ["job"]) } else { Issue.record() }
        if case .version = parse("--version") {} else { Issue.record() }
        if case .version = parse("-V") {} else { Issue.record() }
        #expect(run("version") != nil)
    }

    @Test func helpIsPlainAt80Columns() {
        for c in table.commands {
            let text = CliHelp.command(c, table: table)
            for line in text.split(separator: "\n") { #expect(line.count <= 80, "\(c.name): \(line)") }
            #expect(text.contains("Usage:") && text.hasSuffix("\n") && !text.contains("\u{1B}"))
        }
        for line in CliHelp.top(table).split(separator: "\n") { #expect(line.count <= 80, "\(line)") }
        for t in CliHelp.topicNames { #expect(CliHelp.topic(t) != nil); for line in CliHelp.topic(t)!.split(separator: "\n") { #expect(line.count <= 80, "\(t): \(line)") } }
        #expect(CliHelp.topic("nothing") == nil)
        let exit = CliHelp.topic("exit-codes")!
        for (n, _) in CliHelp.exitCodes { #expect(exit.contains("  \(n)")) }
        #expect(CliHelp.exitCodes.map(\.0) == Array(0...13))
    }

    @Test func helpGoldens() throws {
        let dir = RepoRoot.url.appendingPathComponent("docs/conformance/golden/help")
        func golden(_ name: String) throws -> String { try String(contentsOf: dir.appendingPathComponent("\(name).txt"), encoding: .utf8) }
        #expect(try golden("_top") == CliHelp.top(table) + "")
        for c in table.commands { #expect(try golden(c.path.joined(separator: "-")) == CliHelp.command(c, table: table), "golden help for \(c.name) is out of date: run tools/gen_automation_tables.py --golden") }
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasSuffix(".txt") }
        #expect(files.count == table.commands.count + 1, "a golden file has no command")
    }

    @Test func completionGoldens() throws {
        let dir = RepoRoot.url.appendingPathComponent("docs/conformance/golden/completion")
        for shell in CliCompletion.shells {
            let golden = try String(contentsOf: dir.appendingPathComponent("\(shell).txt"), encoding: .utf8)
            #expect(golden == CliCompletion.script(shell: shell, table: table) + "", "golden completion for \(shell) is out of date: run tools/gen_automation_tables.py --golden")
        }
    }

    @Test func helpTopicGoldens() throws {
        let dir = RepoRoot.url.appendingPathComponent("docs/conformance/golden/topics")
        for topic in CliHelp.topicNames + ["profile"] {
            let golden = try String(contentsOf: dir.appendingPathComponent("\(topic).txt"), encoding: .utf8)
            #expect(golden == CliHelp.topic(topic), "golden help topic \(topic) is out of date: run tools/gen_automation_tables.py --golden")
        }
    }

    @Test func tagsShowTierAndPlatform() {
        let t = CliTable(commands: [
            CliCommand(path: ["thing"], summary: "A group", tier: "safe", platforms: ["mac", "windows"]),
            CliCommand(path: ["thing", "delete"], summary: "Delete it", request: CliRequest(method: "DELETE", route: "/v2/things/{id}"), tier: "destructive", platforms: ["mac"]),
        ])
        #expect(CliHelp.command(t.commands[0], table: t).contains("[destructive] [Mac only]"))
        #expect(CliHelp.command(t.commands[1], table: t).contains("--yes confirms"))
        #expect(CliHelp.tagText(t.commands[1]) == "[destructive] [Mac only]")
    }

    @Test func completionScriptsListTheCommands() {
        for shell in ["bash", "zsh", "fish"] {
            let s = CliCompletion.script(shell: shell, table: table)
            for word in ["keep-awake", "job", "events", "--minutes"] { #expect(s.contains(shell == "fish" && word.hasPrefix("--") ? String(word.dropFirst(2)) : word), "\(shell) lacks \(word)") }
        }
    }

    @Test func schemaDumpsTheTree() {
        let j = table.schemaJSON()
        #expect(j["format"]?.asString == "perch.cli-schema" && j["commands"]?.asArray?.count == table.commands.count)
        #expect(j["commands"]?.asArray?.contains { $0["path"]?.asArray == [.string("job"), .string("wait")] } == true)
    }
}

extension CliCommand {
    init(path: [String], summary: String, request: CliRequest? = nil, tier: String, platforms: [String]) {
        self.init(path: path, summary: summary, description: nil, area: nil, positionals: nil, options: nil, request: request, tier: tier, async: nil, dryRun: nil, confirm: nil,
                  platforms: platforms, output: nil, legacyJson: nil, aliases: nil, examples: nil, exitCodes: nil)
    }
}

@Suite("perch runner")
struct CliRunnerTests {
    func run(_ argv: [String], env: ScriptedCliEnvironment, table: CliTable = .standard) -> (code: Int32, out: String, err: String) {
        let r = CliRunner(env: env, table: table)
        var out = "", err = ""
        r.stdout = { out += $0 }; r.stderr = { err += $0 }
        return (r.run(argv), out, err)
    }
    let ping = ScriptedCliEnvironment.Step(method: "GET", path: "/ping", reply: ScriptedReply(status: 200, body: ["app": "Perch", "version": "2.8.8", "platform": "mac", "apiVersion": "2.0"]), stream: nil)
    func step(_ method: String, _ path: String, _ status: Int, _ body: JSONValue) -> ScriptedCliEnvironment.Step { .init(method: method, path: .string(path), reply: ScriptedReply(status: status, body: body), stream: nil) }

    // A table with a destructive command, for the confirm flow (the core table has none yet).
    let table = CliTable(commands: [
        CliCommand(path: ["thing"], summary: "Things", tier: "safe", platforms: ["mac", "windows"]),
        CliCommand(path: ["thing", "delete"], summary: "Delete a thing",
                   request: CliRequest(method: "DELETE", route: "/v2/things/{id}"), tier: "destructive", platforms: ["mac", "windows"]),
        CliCommand(path: ["thing", "run"], summary: "Run a thing", request: CliRequest(method: "POST", route: "/v2/things/{id}/run"), tier: "guarded", platforms: ["mac", "windows"]),
    ].map { c in
        var c = c
        if c.path.count == 2 { c.positionals = [CliPositional(name: "id", type: "string", ref: nil, enum: nil, required: true, variadic: nil, description: nil)] }
        if c.path == ["thing", "run"] { c.async = true }
        return c
    })

    @Test func destructiveNeedsYes() {
        let e = ScriptedCliEnvironment()
        e.steps = [ping, step("DELETE", "/v2/things/a1", 428, ["ok": false, "error": ["code": "needs-confirmation", "message": "This needs confirmation.", "details": ["effects": ["Deletes the thing."], "plan": [:], "undo": "Settings, Undo"]], "meta": [:]])]
        let r = run(["thing", "delete", "a1"], env: e, table: table)
        #expect(r.code == 13 && r.err.contains("- Deletes the thing.") && r.err.contains("Undo: Settings, Undo") && r.err.contains("--yes"))
        // With --yes the confirmation goes with the first request.
        let y = ScriptedCliEnvironment()
        y.steps = [ping, step("DELETE", "/v2/things/a1?confirm=true", 200, ["ok": true, "data": ["message": "Deleted."], "meta": [:]])]
        #expect(run(["thing", "delete", "a1", "--yes"], env: y, table: table).code == 0 && y.problems.isEmpty)
    }

    @Test func aTerminalIsAskedFirst() {
        let refuse: JSONValue = ["ok": false, "error": ["code": "needs-confirmation", "message": "Delete the thing?", "details": ["effects": ["Deletes the thing."]]], "meta": [:]]
        let yes = ScriptedCliEnvironment()
        yes.stdinIsTTY = true; yes.stderrIsTTY = true; yes.answers = ["y"]
        yes.steps = [ping, step("DELETE", "/v2/things/a1", 428, refuse), ping, step("DELETE", "/v2/things/a1?confirm=true", 200, ["ok": true, "data": ["message": "Deleted."], "meta": [:]])]
        let r = run(["thing", "delete", "a1"], env: yes, table: table)
        #expect(r.code == 0 && r.out == "Deleted.\n" && yes.problems.isEmpty && r.err.contains("Continue? [y/N]"))
        let no = ScriptedCliEnvironment()
        no.stdinIsTTY = true; no.stderrIsTTY = true; no.answers = ["n"]
        no.steps = [ping, step("DELETE", "/v2/things/a1", 428, refuse)]
        #expect(run(["thing", "delete", "a1"], env: no, table: table).code == 13)
    }

    @Test func aJobPrintsItsIdAndWaitFollowsIt() {
        let job: (String, Int) -> JSONValue = { state, seq in ["jobId": "j_1", "kind": "thing.run", "state": .string(state), "updateSeq": .num(seq), "target": ["kind": "thing", "id": "a1", "name": "Alpha"]] }
        let e = ScriptedCliEnvironment()
        e.steps = [ping, step("POST", "/v2/things/a1/run", 202, ["ok": true, "data": job("accepted", 1), "meta": [:]])]
        let r = run(["thing", "run", "a1"], env: e, table: table)
        #expect(r.code == 0 && r.out == "Accepted job j_1 (thing.run: Alpha)\n")
        let w = ScriptedCliEnvironment()
        var done = job("succeeded", 3); done = .object(done.asObject!.merging(["result": ["status": "ok"], "finishedAt": "t", "startedAt": "t"]) { $1 })
        w.steps = [ping, step("POST", "/v2/things/a1/run", 202, ["ok": true, "data": job("accepted", 1), "meta": [:]]), step("GET", "/v2/jobs/j_1/wait?timeout=25&since=1", 200, ["ok": true, "data": done, "meta": [:]])]
        let rw = run(["thing", "run", "a1", "--wait"], env: w, table: table)
        #expect(rw.code == 0 && rw.out.contains("Accepted job") && rw.out.contains("Job j_1: succeeded") && w.problems.isEmpty)
        let q = ScriptedCliEnvironment()
        q.steps = [ping, step("POST", "/v2/things/a1/run", 202, ["ok": true, "data": job("accepted", 1), "meta": [:]])]
        #expect(run(["thing", "run", "a1", "-q"], env: q, table: table).out == "j_1\n")
    }

    @Test func failedJobExitsByItsErrorCode() {
        let e = ScriptedCliEnvironment()
        let failed: JSONValue = ["jobId": "j_1", "kind": "k", "state": "failed", "updateSeq": 2, "error": ["code": "permission-denied", "message": "No Accessibility."], "finishedAt": "t", "startedAt": "t"]
        e.steps = [ping, step("GET", "/v2/jobs/j_1", 200, ["ok": true, "data": failed, "meta": [:]])]
        let r = run(["job", "show", "j_1"], env: e)
        #expect(r.code == 6 && r.out.contains("error: No Accessibility."))
    }

    @Test func tokenReReadOnAFirstRefusal() {
        let e = ScriptedCliEnvironment()
        let old = CliDiscovery(port: 47615, token: "old", pid: 1, path: "p")
        e.discovery = .found(old)
        e.steps = [ping, step("GET", "/v2/state", 401, ["ok": false, "error": ["code": "unauthorized", "message": "No."], "meta": [:]]), step("GET", "/v2/state", 200, ["ok": true, "data": ["app": "Perch"], "meta": [:]])]
        // After the first refusal the tool looks at automation.json again; here it has a new token.
        final class Swapper: @unchecked Sendable { var swapped = false }
        let s = Swapper()
        let wrapper = SwappingEnvironment(inner: e, onSend: { call in
            if call.path == "/v2/state", !s.swapped { s.swapped = true; e.discovery = .found(CliDiscovery(port: 47615, token: "new", pid: 1, path: "p")) }
        })
        let r = CliRunner(env: wrapper)
        var out = ""
        r.stdout = { out += $0 }
        #expect(r.run(["state"]) == 0 && out.contains("\"app\""))
        #expect(e.received.last?.headers["Authorization"] == "Bearer new")
    }

    @Test func launchStartsPerchAndWaits() {
        let e = ScriptedCliEnvironment()
        e.discovery = .missing(path: "p")
        let r = run(["state", "--launch"], env: e)
        #expect(e.launched && r.code == 3 && e.sleeps.count == 40)
    }

    @Test func legacyUnreachableMidwayIsThree() {
        let e = ScriptedCliEnvironment()
        e.steps = [ping, .init(method: "POST", path: "/v2/command", reply: ScriptedReply(status: 0, body: nil, error: .unreachable), stream: nil)]
        #expect(run(["focus-dim", "on"], env: e).code == 3)
        let t = ScriptedCliEnvironment()
        t.steps = [ping, .init(method: "POST", path: "/v2/command", reply: ScriptedReply(status: 0, body: nil, error: .timedOut), stream: nil)]
        #expect(run(["focus-dim", "on"], env: t).code == 9)
    }

    @Test func bodyFromFileAndOptions() {
        let t = CliTable(commands: [{
            var c = CliCommand(path: ["thing"], summary: "x", request: CliRequest(method: "POST", route: "/v2/things", query: nil, body: nil, bodyFromFile: "from-file", rpc: nil), tier: "guarded", platforms: ["mac"])
            c.options = [CliOption(name: "from-file", short: nil, type: "path", ref: nil, enum: nil, min: nil, max: nil, default: nil, required: nil, repeatable: nil, description: nil, legacyNames: nil)]
            return c
        }()])
        let e = ScriptedCliEnvironment()
        e.files["in.json"] = Data("{\"name\":\"X\"}".utf8)
        e.steps = [ping, step("POST", "/v2/things", 200, ["ok": true, "data": [:], "meta": [:]])]
        #expect(run(["thing", "--from-file", "in.json", "--raw"], env: e, table: t).code == 2)       // an unknown flag is refused
        let ok = ScriptedCliEnvironment()
        ok.files["in.json"] = Data("{\"name\":\"X\"}".utf8)
        ok.steps = [ping, step("POST", "/v2/things", 200, ["ok": true, "data": [:], "meta": [:]])]
        #expect(run(["thing", "--from-file", "in.json"], env: ok, table: t).code == 0)
        #expect(JSONValue.parse(ok.received.last?.body ?? Data())?["name"]?.asString == "X")
        let bad = ScriptedCliEnvironment()
        bad.steps = [ping]
        #expect(run(["thing", "--from-file", "missing.json"], env: bad, table: t).code == 2)
    }
}

/// Lets a test change what the environment says between calls.
final class SwappingEnvironment: CliEnvironment {
    let inner: ScriptedCliEnvironment
    let onSend: (CliCall) -> Void
    init(inner: ScriptedCliEnvironment, onSend: @escaping (CliCall) -> Void) { self.inner = inner; self.onSend = onSend }
    var variables: [String: String] { inner.variables }
    var toolVersion: String { inner.toolVersion }
    func discover(hostFile: String?) -> CliDiscoveryResult { inner.discover(hostFile: hostFile) }
    func launchPerch() { inner.launchPerch() }
    func send(_ call: CliCall, to discovery: CliDiscovery) throws -> CliReply { let r = try inner.send(call, to: discovery); onSend(call); return r }
    func stream(_ call: CliCall, to discovery: CliDiscovery, until: Date?, onLine: (String) -> Bool) throws { try inner.stream(call, to: discovery, until: until, onLine: onLine) }
    func sleep(_ seconds: Double) { inner.sleep(seconds) }
    func now() -> Date { inner.now() }
    var stdinIsTTY: Bool { inner.stdinIsTTY }
    var stderrIsTTY: Bool { inner.stderrIsTTY }
    var stdoutIsTTY: Bool { inner.stdoutIsTTY }
    func readLine() -> String? { inner.readLine() }
    func readFile(_ path: String) -> Data? { inner.readFile(path) }
    func readStdin() -> Data { inner.readStdin() }
    func writeFile(_ path: String, _ data: Data) -> Bool { inner.writeFile(path, data) }
}
