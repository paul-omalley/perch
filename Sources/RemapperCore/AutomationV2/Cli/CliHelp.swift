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

    public static let topicNames = ["ids", "tiers", "jobs", "json", "exit-codes", "automation", "settings"]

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
        if let os = c.options, !os.isEmpty {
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
            out += "\nAlso: " + extras.joined(separator: "; ") + ".\n"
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
        case "tiers":
            return "Tiers\n\n" + wrap("Every command has a tier. safe: harmless toggles and reads, allowed from the tool, perch:// links and Shortcuts. guarded: can run things, launch things, send keystrokes, move data off the machine or change what runs: the tool only, unless Settings, Automation lets links run any command (Shortcuts ask first). destructive: deletes, resets, forgets, restores and overwriting imports: the tool only, and only with --yes (or a yes at the prompt). A link or a shortcut can never run one.", width).joined(separator: "\n") + "\n"
        case "ids":
            return "Ids and names\n\n" + wrap("Everything has a stable id and, mostly, a name. Wherever a command takes a reference, Perch tries: an exact id, then an exact name (case does not matter), then a name that starts with the text if only one does. Two or more matches is exit 12 and the candidates are listed. --fuzzy adds a last step: a name that contains the text. --exact stops after the exact name. Devices use their Perch ids (for example istPro or mxMaster3S); an unregistered USB device is usb-<vendor>-<product>.", width).joined(separator: "\n") + "\n"
        case "jobs":
            return "Jobs\n\n" + wrap("Anything that can take more than a few seconds runs as a job: the command prints Accepted job j_... and exits 0. Add --wait to follow it: progress goes to stderr, the result to stdout, and the exit code says how it went (0 done, 1 partly done, 11 cancelled, 9 if --timeout ran out first; the job keeps running). perch job list, show, wait and cancel work on any job by id. Jobs live in memory only and are forgotten when Perch quits.", width).joined(separator: "\n") + "\n"
        case "json":
            return "JSON output\n\n" + wrap("--json prints the response data as JSON. On an error it prints the error object and the exit code is set as usual. --envelope prints the whole API envelope ({ok, data or error, meta}) on any command. The older commands (perch focus-dim toggle, perch set, perch get, perch action, perch macro, perch workspace run, perch state, perch commands) keep the reply shape they always had with --json: {ok, message, value, state}, or {ok:false, error, code}.", width).joined(separator: "\n") + "\n"
        case "automation":
            return "Automation\n\n" + wrap("Perch runs a local control server on 127.0.0.1. The perch tool reads its address and token from automation.json (Mac: ~/Library/Application Support/TrackballRemapper). Settings, Automation has the switches: Allow automation, Allow perch:// links, Let links run any command. Use --host-file or PERCH_AUTOMATION_DIR to point the tool at another automation.json. perch doctor checks the connection. The HTTP API is described in docs/cli-api-v2.md; perch schema prints the command tree.", width).joined(separator: "\n") + "\n"
        case "settings":
            return "Settings\n\n" + wrap("perch set <key> <value> and perch get <key> reach a short list of settings that are safe for automation (scroll.direction, scroll.smooth, pointer.slowFactor, keep-awake.allowScreenSaver, focus-dim.mode, focus-dim.strength, keystrokes.showKeys, keystrokes.sound, keystrokes.volume, keystrokes.returnBell). The full settings registry arrives with the setting command.", width).joined(separator: "\n") + "\n"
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
