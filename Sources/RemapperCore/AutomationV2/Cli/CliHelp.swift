import Foundation

/// Help text from the table (docs/cli-api-v2.md section 12.2): plain text at 80 columns, the same on every platform, so a golden test can compare it.
public enum CliHelp {
    public static let width = 80

    public static let exitCodes: [(Int, String)] = [
        (0, "done"),
        (1, "general failure, or a job that finished partly"),
        (2, "usage: bad flags or missing arguments"),
        (3, "Perch is not running"),
        (4, "not authorised (the token was refused)"),
        (5, "validation failed (a value out of range or not allowed)"),
        (6, "permission denied (an OS permission or a tier forbids it)"),
        (7, "not available on this platform or build"),
        (8, "not found"),
        (9, "timed out (a job keeps running)"),
        (10, "conflict or busy"),
        (11, "the job was cancelled"),
        (12, "ambiguous: more than one item matches"),
        (13, "needs confirmation: run again with --yes"),
    ]

    public static let topicNames = ["ids", "tiers", "jobs", "json", "event-stream", "scripting", "exit-codes", "automation", "settings"]

    // MARK: Top level and groups

    public static func top(_ table: CliTable) -> String {
        var out = "perch: control a running Perch from a terminal\n\nUsage:\n  perch <command> [options]\n  perch <command> --help\n  perch help <command or topic>\n\nCommands:\n"
        out += list(table.topLevel, table: table, prefixLength: 0)
        out += "\nGlobal options:\n" + globalOptions()
        out += "\nTopics (perch help <topic>):\n" + indent(wrap(topicNames.joined(separator: ", "), width - 2), 2) + "\n"
        out += "\n" + wrap("Exit codes: 0 done, 2 usage, 3 Perch is not running, 4 not authorised. See perch help exit-codes.", width).joined(separator: "\n") + "\n"
        return out
    }

    static func list(_ commands: [CliCommand], table: CliTable, prefixLength: Int) -> String {
        let names = commands.map { $0.path[prefixLength...].joined(separator: " ") }
        let w = min(max(names.map(\.count).max() ?? 0, 8), 24) + 2
        var out = ""
        for (c, name) in zip(commands, names) {
            let tags = tagText(c)
            let text = c.summary + (tags.isEmpty ? "" : " " + tags)
            let lines = wrap(text, width - 2 - w)
            for (i, line) in lines.enumerated() {
                out += "  " + (i == 0 ? name.padding(toLength: w, withPad: " ", startingAt: 0) : String(repeating: " ", count: w)) + line + "\n"
            }
            if name.count > w - 2 && lines.isEmpty { out += "  \(name)\n" }
        }
        return out
    }

    static func tagText(_ c: CliCommand) -> String {
        var tags: [String] = []
        if c.tier != "safe" { tags.append("[\(c.tier)]") }
        if Set(c.platforms) == ["mac"] { tags.append("[Mac only]") } else if Set(c.platforms) == ["windows"] { tags.append("[Windows only]") }
        return tags.joined(separator: " ")
    }

    public static func globalOptions() -> String {
        var out = ""
        let names = CliGlobals.specs.map { s -> String in
            var n = s.short.map { "-\($0), " } ?? "    "
            n += "--\(s.name)"; if let v = s.value { n += " \(v)" }
            return n
        }
        let w = (names.map(\.count).max() ?? 0) + 2
        for (n, s) in zip(names, CliGlobals.specs) {
            let lines = wrap(s.summary, width - 2 - w)
            for (i, line) in lines.enumerated() { out += "  " + (i == 0 ? n.padding(toLength: w, withPad: " ", startingAt: 0) : String(repeating: " ", count: w)) + line + "\n" }
        }
        return out
    }

    // MARK: A command or group

    public static func command(_ c: CliCommand, table: CliTable) -> String {
        var out = "perch \(c.name): \(c.summary)\n\nUsage:\n  \(usage(c, table: table))\n"
        if let d = c.description, !d.isEmpty { out += "\n" + wrap(d, width).joined(separator: "\n") + "\n" }
        let tags = tagText(c)
        if !tags.isEmpty { out += "\n" + tags + "\n" }
        if table.hasChildren(c.path) {
            out += "\nCommands:\n" + list(table.children(of: c.path), table: table, prefixLength: c.path.count)
        }
        if let ps = c.positionals, !ps.isEmpty {
            out += "\nArguments:\n"
            let names = ps.map { p in "<\(p.name)>" + ((p.variadic ?? false) ? "..." : "") }
            let w = min((names.map(\.count).max() ?? 0), 24) + 2
            for (p, n) in zip(ps, names) {
                var d = p.description ?? ""
                if let e = p.enum { d += (d.isEmpty ? "" : " ") + "One of: \(e.joined(separator: ", "))." }
                if !p.isRequired { d += (d.isEmpty ? "" : " ") + "Optional." }
                out += twoColumn(n, d, w)
            }
        }
        let os = c.shownOptions
        if !os.isEmpty {
            out += "\nOptions:\n"
            let names = os.map { o -> String in
                var n = o.short.map { "-\($0), " } ?? "    "
                n += "--\(o.name)"
                if let p = placeholder(o) { n += " \(p)" }
                return n
            }
            let w = min((names.map(\.count).max() ?? 0), 30) + 2
            for (o, n) in zip(os, names) {
                var d = o.description ?? ""
                if !c.isLegacy, let lo = o.min, let hi = o.max { d += " (\(num(lo)) to \(num(hi)))" }
                else if !c.isLegacy, let lo = o.min { d += " (at least \(num(lo)))" }
                if let def = o.default, let t = def.asString ?? def.asDouble.map(num) ?? def.asBool.map({ $0 ? "true" : "false" }) { d += " (default \(t))" }
                if o.repeatable ?? false { d += " Can be repeated." }
                out += twoColumn(n, d, w)
            }
        }
        if c.async ?? false || c.dryRun ?? false || c.isDestructive {
            var extras: [String] = []
            if c.async ?? false { extras.append("--wait follows the job to the end") }
            if c.dryRun ?? false { extras.append("--dry-run shows what would change") }
            if c.isDestructive { extras.append("--yes confirms (asked on a terminal otherwise)") }
            out += "\n" + wrap("Also: " + extras.joined(separator: "; ") + ".", width).joined(separator: "\n") + "\n"
        }
        out += "\n" + wrap("Global options: --json, --envelope, --quiet, --timeout, --yes, --wait, --dry-run, --port, --host-file, --launch, --fuzzy, --exact, --lenient (see perch --help).", width).joined(separator: "\n") + "\n"
        if let ex = c.examples, !ex.isEmpty {
            out += "\nExamples:\n"
            for e in ex { out += "  \(e.command)\n" + wrap(e.description, width - 6).map { "      \($0)\n" }.joined() }
        }
        var codes: Set<Int> = [0, 2, 3, 4]
        if c.request != nil { codes.formUnion([1, 6, 8]) }
        for e in c.exitCodes ?? [] { codes.insert(e) }
        if c.async ?? false { codes.formUnion([1, 9, 11]) }
        if c.isDestructive { codes.insert(13) }
        if c.request?.rpc != nil { codes.formUnion([5]) }
        out += "\nExit codes:\n"
        for (n, text) in exitCodes where codes.contains(n) { out += "  \(n)  \(text)\n" }
        return out
    }

    public static func usage(_ c: CliCommand, table: CliTable) -> String {
        var u = "perch \(c.name)"
        if table.hasChildren(c.path) && c.request == nil && (c.positionals ?? []).isEmpty { return u + " <command> [options]" }
        u += " [options]"
        for o in (c.options ?? []).filter({ $0.required ?? false && !$0.isHidden }) { u += " --\(o.name)" + (placeholder(o).map { " \($0)" } ?? "") }
        for p in c.positionals ?? [] {
            let n = "<\(p.name)>" + ((p.variadic ?? false) ? "..." : "")
            u += p.isRequired ? " \(n)" : " [\(n)]"
        }
        return u
    }

    public static func placeholder(_ o: CliOption) -> String? {
        switch o.type {
        case "bool": return nil
        case "int": return "<n>"
        case "number": return "<number>"
        case "string": return "<text>"
        case "enum": return "<\((o.enum ?? []).joined(separator: "|"))>"
        case "duration": return "<duration>"
        case "path": return "<file>"
        case "ref": return "<ref>"
        case "list": return "<a,b>"
        default: return "<value>"
        }
    }

    // MARK: Topics

    public static func topic(_ name: String) -> String? {
        switch name {
        case "exit-codes":
            return "Exit codes\n\n" + exitCodes.map { "  \($0.0)".padding(toLength: 5, withPad: " ", startingAt: 0) + $0.1 }.joined(separator: "\n")
                + "\n\n" + wrap("Exit 1 is also used when a job finished with some items failed. Codes 3 and 4 keep the meaning they have always had.", width).joined(separator: "\n") + "\n"
        case "ids":
            return wrap("Names and ids\n\nEvery workspace, macro, device and job has an id that never changes and (mostly) a name that can. Wherever perch wants a reference you can give either. It looks for, in order: an exact id, an exact name (ignoring case), then a name that starts with what you typed. The first step that finds anything wins; if it finds several the answer is ambiguous (exit 12) and lists them. --fuzzy adds a last step that matches any part of a name; --exact stops after the exact name. Quote names that hold spaces.\n\nDevices use their existing ids (istPro, mxMaster3S, trackpad, kbd-<vid>-<pid>, usb-<vid>-<pid> for one nobody registered). Windows are w<number>. Jobs are j_ and 32 hex digits.", width).joined(separator: "\n") + "\n"
        case "tiers":
            return wrap("Permission tiers\n\nsafe: harmless toggles and reads. Anyone with the token, links and shortcuts may run them.\nguarded: can run things, launch things, send keystrokes, write hardware or move data off the computer. Needs the token. A perch:// link may run one only when Let links run any command is on.\ndestructive: deletes, resets, forgets and restores. Token only, never a link or shortcut, and it must be confirmed: perch asks (when you are at a terminal) or needs --yes. Without it the command prints what it would do and exits 13.\n\nperch help <command> shows a command's tier as [guarded] or [destructive].", width).joined(separator: "\n") + "\n"
        case "jobs":
            return wrap("Jobs\n\nA command that can take more than a few seconds (running a workspace or a macro, a backup, a sync) starts a job and prints \"Accepted job j_...\". The command returns at once with exit 0. Add --wait to follow it: progress goes to stderr, the per-item results to stdout, and the exit code says how it went (0 ok, 1 partial, 9 timed out, 11 cancelled, otherwise the code of its error). --timeout bounds the wait (60 seconds by default); the job keeps running if it runs out.\n\nperch job list | show <id> | wait <id> | cancel <id>. Cancelling is cooperative: steps already done stay done. Jobs live only in memory: the last 100 finished ones are kept, for an hour.", width).joined(separator: "\n") + "\n"
        case "json":
            return wrap("Machine output\n\nNew commands: --json prints the reply's data as one JSON document; --envelope prints the whole envelope {ok, data|error, meta}. On an error --json prints the error object to stdout and the exit code is set as usual.\n\nThe older commands (perch focus-dim toggle, set, get, action, macro, workspace run, state, commands) keep their old --json output exactly: {\"ok\":true,\"message\":\"...\",\"value\":...,\"state\":{...}} or {\"ok\":false,\"error\":\"...\"}, with an added \"code\" on errors. Give one of them --envelope, --wait or --dry-run and it prints the envelope instead.\n\nperch events --json prints one event object per line.", width).joined(separator: "\n") + "\n"
        case "automation":
            return wrap("How perch reaches Perch\n\nPerch writes automation.json (port, token, process id) in its data folder while it runs (Mac: ~/Library/Application Support/TrackballRemapper, Windows: %APPDATA%\\Perch). The tool reads it, checks the process is alive, pings, and sends the token. If the token is refused it reads the file once more (Perch may have restarted). Exit 3 means Perch is not running (--launch starts it); exit 4 means the token was refused. PERCH_AUTOMATION_DIR or --host-file points at another folder; --port overrides the port.\n\nperch doctor checks every step and says what to fix.", width).joined(separator: "\n") + "\n"
        case "settings":
            return wrap("Settings\n\nperch setting list shows every setting with its type and tier, and with --values what it is now. Keys are the same on the Mac and Windows: ring.diameter, keepAwake.lowBatteryPercent, device.dpi, computer.sync.folder. perch setting describe <key> shows the allowed values and the default; get prints the value; set <key> <value> changes it (a value outside the range is refused, not trimmed); reset, reset-section and reset-all put defaults back; validate and apply take a JSON file of changes (apply is all or nothing); diff lists what is not at its default; export and import move settings as a file. A mouse can keep its own copy of the gate, effects, pointerSpeed and scroll settings: add --device <id>. Settings that write a device (device.dpi and others) run in the background and print a job. Secrets (the sync password and headers, the backup passphrase, the automation token) are never shown or set here, and the automation switches (Allow automation, links, links run any command) can be read but not changed. perch set <key> <value> and perch get <key> still work with the ten settings automation has always had (scroll.direction, scroll.smooth, pointer.slowFactor, keep-awake.allowScreenSaver, focus-dim.mode, focus-dim.strength, keystrokes.showKeys, keystrokes.sound, keystrokes.volume, keystrokes.returnBell), which are also aliases of the canonical keys.", width).joined(separator: "\n") + "\n"
        case "event-stream":
            return wrap("Events\n\nperch events follows what happens in Perch and prints one line per event: a feature switching (feature.changed), a job moving (job.updated), a device coming or going (device.connected, device.disconnected), a mouse set up, renamed or forgotten (device.changed), a button binding added, changed, removed or moved (binding.changed), displays changing (display.changed), settings, workspaces and macros changing (setting.changed, workspace.changed, macro.changed), the Home list (home.changed), sync moving between idle, syncing and error (sync.changed) and a backup file being written (backup.created). --filter (or --types) takes names or prefixes with a star, for example job.updated,device.*. --since N replays events after that number (Perch keeps the last 500; if it has forgotten them it says events were lost: read the state again). --count N stops after N events and --timeout 30s after that long, with exit 0. --json prints one event object per line. A dropped connection is retried up to five times from the last event; Perch quitting ends the command with exit 3.", width).joined(separator: "\n") + "\n"
        case "scripting":
            return wrap("Scripting\n\nEvery command exits 0 when it worked and by the table in perch help exit-codes when it did not, so a script can use if, && and ||. Use --json (or --envelope) and a JSON tool such as jq to read results. Names can change but ids do not, so keep the id from a list (--quiet prints only ids). Anything that takes time is a job: add --wait and use the exit code, or keep the job id and run perch job wait <id> later. A command that changes things asks for --yes when it is destructive; without a terminal it never waits for an answer. To react to something, run perch events --filter job.updated --json and read the lines. Point at a scratch copy of Perch with PERCH_AUTOMATION_DIR. perch doctor says what is wrong when nothing works; perch log tail shows the end of Perch's own log with secrets taken out.", width).joined(separator: "\n") + "\n"
        case "profile":
            return wrap("Profiles\n\nPerch has no profile switching. Which bindings apply is decided automatically by the device and the front app, and the only global switch is Pause (perch perch pause, resume or toggle). So there is no perch profile use command. perch capabilities lists profileSwitching as not available, with this reason. perch profile active says which device and app Perch is choosing bindings for, and which profiles apply.", width).joined(separator: "\n") + "\n"
        default: return nil
        }
    }

    // MARK: Text helpers

    static func num(_ n: Double) -> String { n == n.rounded() ? String(Int(n)) : String(n) }

    static func twoColumn(_ left: String, _ right: String, _ w: Int) -> String {
        var out = ""
        let lines = wrap(right, width - 2 - w)
        if left.count > w - 2 { out += "  \(left)\n"; for l in lines { out += "  " + String(repeating: " ", count: w) + l + "\n" }; return out }
        if lines.isEmpty { return "  \(left)\n" }
        for (i, l) in lines.enumerated() { out += "  " + (i == 0 ? left.padding(toLength: w, withPad: " ", startingAt: 0) : String(repeating: " ", count: w)) + l + "\n" }
        return out
    }

    static func indent(_ lines: [String], _ n: Int) -> String { lines.map { String(repeating: " ", count: n) + $0 }.joined(separator: "\n") }

    /// Greedy word wrap.
    public static func wrap(_ text: String, _ columns: Int) -> [String] {
        var lines: [String] = []
        for paragraph in text.components(separatedBy: "\n") {
            var line = ""
            for word in paragraph.split(separator: " ", omittingEmptySubsequences: true) {
                if line.isEmpty { line = String(word) }
                else if line.count + 1 + word.count <= columns { line += " " + word }
                else { lines.append(line); line = String(word) }
            }
            if !line.isEmpty || paragraph.isEmpty { lines.append(line) }
        }
        return lines
    }
}
