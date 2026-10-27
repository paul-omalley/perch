import Foundation

/// The global flags of docs/cli-api-v2.md section 12.2.
public struct CliGlobals: Equatable, Sendable {
    public var json = false, envelope = false, quiet = false, yes = false, wait = false, dryRun = false, includeSensitive = false
    public var launch = false, fuzzy = false, exact = false, lenient = false, noColor = false, help = false, version = false
    public var timeout: Double?          // seconds
    public var port: Int?
    public var hostFile: String?
    public init() {}

    public struct Spec { public var name: String; public var short: String?; public var value: String?; public var summary: String }
    /// Listed in help and used by the parser, in this order.
    public static let specs: [Spec] = [
        Spec(name: "json", short: nil, value: nil, summary: "Machine output: JSON instead of text"),
        Spec(name: "envelope", short: nil, value: nil, summary: "Print the whole API envelope as JSON"),
        Spec(name: "quiet", short: "q", value: nil, summary: "Print only ids (lists) or nothing (actions)"),
        Spec(name: "timeout", short: nil, value: "<duration>", summary: "Bound a request (default 15s) or a --wait (default 60s)"),
        Spec(name: "yes", short: "y", value: nil, summary: "Confirm a destructive command"),
        Spec(name: "wait", short: "w", value: nil, summary: "On a job command, follow the job to the end"),
        Spec(name: "dry-run", short: nil, value: nil, summary: "Show what would change, change nothing"),
        Spec(name: "include-sensitive", short: nil, value: nil, summary: "On exports, include sensitive content"),
        Spec(name: "port", short: nil, value: "<n>", summary: "Use this port instead of the one in automation.json"),
        Spec(name: "host-file", short: nil, value: "<path>", summary: "Use this automation.json (and the token beside it)"),
        Spec(name: "launch", short: nil, value: nil, summary: "Start Perch first and wait up to 10 seconds"),
        Spec(name: "fuzzy", short: nil, value: nil, summary: "Let a name match text it contains"),
        Spec(name: "exact", short: nil, value: nil, summary: "Match whole names only (no prefixes)"),
        Spec(name: "lenient", short: nil, value: nil, summary: "Accept and ignore unknown options (PERCH_LENIENT=1)"),
        Spec(name: "no-color", short: nil, value: nil, summary: "No ANSI colour (also NO_COLOR)"),
        Spec(name: "help", short: "h", value: nil, summary: "Show help"),
        Spec(name: "version", short: "V", value: nil, summary: "Show the version"),
    ]
}

public struct CliUsageError: Error, Equatable {
    public var message: String
    /// The path to print a usage line for (empty: the top level).
    public var usagePath: [String]?
    public var suggestion: String?
    public init(_ message: String, usagePath: [String]? = nil, suggestion: String? = nil) { self.message = message; self.usagePath = usagePath; self.suggestion = suggestion }
}

/// A command with its arguments bound.
public struct CliInvocation {
    public var command: CliCommand
    public var positionals: [String: String]
    public var options: [String: JSONValue]
    public var globals: CliGlobals
    /// Lines for stderr (an unknown option on a legacy form).
    public var warnings: [String]
    /// The words typed after the command path, kept for handlers that parse their own.
    public var rest: [String]
}

public enum CliParsed {
    case run(CliInvocation)
    /// Print help (path empty for the top level) to stdout, exit 0.
    case help([String])
    case version
    case usage(CliUsageError)
    /// A legacy spelling the table does not cover (flags between the words); run it as the old tool did.
    case legacy(AutomationInvocation, globals: CliGlobals, warnings: [String])
}

public enum CliDuration {
    /// `30` and `30s` are seconds, `2m` minutes, `1h` hours, `500ms` milliseconds. Returns milliseconds.
    public static func parse(_ text: String) -> Int? {
        let t = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard !t.isEmpty else { return nil }
        let units: [(String, Double)] = [("ms", 1), ("s", 1000), ("m", 60_000), ("h", 3_600_000)]
        for (suffix, mult) in units where t.hasSuffix(suffix) {
            if suffix == "s", t.hasSuffix("ms") { continue }
            if let n = Double(t.dropLast(suffix.count)), n >= 0 { return Int((n * mult).rounded()) }
            return nil
        }
        if let n = Double(t), n >= 0 { return Int((n * 1000).rounded()) }
        return nil
    }
}

public enum CliParser {
    public static func parse(_ argv: [String], table: CliTable = .standard, environment: [String: String] = [:]) -> CliParsed {
        var words = argv
        // One argument holding several words (as Apple Shortcuts passes text in) is split the way a shell would.
        if words.count == 1, words[0].contains(" ") { words = Automation.words(words[0]) }

        // 1. Pull out the global flags, wherever they are (before `--`).
        var g = CliGlobals()
        var rest: [String] = []
        var i = 0
        var afterDashes = false
        var usageError: CliUsageError?
        func value(_ name: String) -> String? {
            if i + 1 < words.count { i += 1; return words[i] }
            usageError = CliUsageError("--\(name) needs a value."); return nil
        }
        while i < words.count {
            let w = words[i]
            if afterDashes || !w.hasPrefix("-") || w == "-" { rest.append(w); i += 1; continue }
            if w == "--" { afterDashes = true; rest.append(w); i += 1; continue }
            var name = w.hasPrefix("--") ? String(w.dropFirst(2)) : String(w.dropFirst(1))
            var inline: String?
            if let eq = name.firstIndex(of: "="), w.hasPrefix("--") { inline = String(name[name.index(after: eq)...]); name = String(name[..<eq]) }
            let spec = w.hasPrefix("--") ? CliGlobals.specs.first { $0.name == name } : CliGlobals.specs.first { $0.short == name }
            guard let spec else { rest.append(w); i += 1; continue }
            switch spec.name {
            case "json": g.json = true
            case "envelope": g.envelope = true
            case "quiet": g.quiet = true
            case "yes": g.yes = true
            case "wait": g.wait = true
            case "dry-run": g.dryRun = true
            case "include-sensitive": g.includeSensitive = true
            case "launch": g.launch = true
            case "fuzzy": g.fuzzy = true
            case "exact": g.exact = true
            case "lenient": g.lenient = true
            case "no-color": g.noColor = true
            case "help": g.help = true
            case "version": g.version = true
            case "timeout":
                guard let v = inline ?? value("timeout") else { return .usage(usageError!) }
                guard let ms = CliDuration.parse(v) else { return .usage(CliUsageError("--timeout is a duration such as 30, 30s or 2m, not \"\(v)\".")) }
                g.timeout = Double(ms) / 1000
            case "port":
                guard let v = inline ?? value("port") else { return .usage(usageError!) }
                guard let n = Int(v), (1...65535).contains(n) else { return .usage(CliUsageError("--port is a number from 1 to 65535, not \"\(v)\".")) }
                g.port = n
            case "host-file":
                guard let v = inline ?? value("host-file") else { return .usage(usageError!) }
                g.hostFile = v
            default: break
            }
            i += 1
        }
        if rest.first == "--" { rest.removeFirst() }          // `perch -- ping`: nothing to end, the words that follow are the command
        if environment["PERCH_LENIENT"] == "1" { g.lenient = true }
        if environment["NO_COLOR"] != nil { g.noColor = true }

        // 2. The command words: the plain words before the first option.
        var lead: [String] = []
        for w in rest { if w.hasPrefix("-") && w != "-" { break }; lead.append(w) }

        if lead.isEmpty {
            if g.version { return .version }
            if rest.isEmpty || g.help { return .help([]) }
            // Only flags: maybe a legacy spelling, otherwise an unknown option at the top level.
            if let legacy = legacyFallback(rest, g, table) { return legacy }
            let bad = rest.first ?? ""
            if g.lenient, bad.hasPrefix("-"), let at = words.firstIndex(of: bad) {                 // --lenient: an unknown option before the command is ignored
                var again = words; again.remove(at: at)
                return parse(again, table: table, environment: environment)
            }
            return .usage(CliUsageError("unknown option \(bad)", usagePath: [], suggestion: nil))
        }
        if g.version && lead.count == 0 { return .version }

        guard let (command, length) = table.longestMatch(lead) else {
            if let legacy = legacyFallback(rest, g, table) { return legacy }
            let top = table.topLevel.map { $0.path[0] }
            var message = "unknown command \"\(lead[0])\""
            var suggestion: String?
            if let s = V2Router.suggest(lead[0], from: top) { message += " (did you mean \(s)?)"; suggestion = s }
            return .usage(CliUsageError(message, usagePath: [], suggestion: suggestion))
        }
        let afterPath = Array(rest.dropFirst(length))
        let isGroup = command.request == nil && table.hasChildren(command.path) && (command.positionals ?? []).isEmpty

        if g.help { return .help(command.path) }

        // A group asked for something below it that does not exist.
        if isGroup {
            if let legacy = legacyFallback(rest, g, table) { return legacy }       // flags between the words, as the old tool allowed
            if let flag = afterPath.first, flag.hasPrefix("-"), flag != "-", table.children(of: command.path).contains(where: { $0.isLegacy }), let at = words.firstIndex(of: flag) {
                // An option this form does not know, before the verb (perch focus-dim --bogus on): the old forms warn and go on.
                var again = words; again.remove(at: at)
                let name = flag.drop { $0 == "-" }.split(separator: "=").first.map(String.init) ?? flag
                let parsed = parse(again, table: table, environment: environment)
                if case .run(var inv) = parsed, !g.lenient { inv.warnings.insert("perch: warning: unknown option --\(name). It is ignored for now and will be an error in a later release.", at: 0); return .run(inv) }
                return parsed
            }
            if let next = afterPath.first, !next.hasPrefix("-") {
                let names = table.children(of: command.path).map { $0.path.last! }
                var message = "unknown command \"\(command.name) \(next)\""
                if let s = V2Router.suggest(next, from: names) { message += " (did you mean \(command.name) \(s)?)" }
                return .usage(CliUsageError(message, usagePath: command.path))
            }
            return .usage(CliUsageError("\(command.name) needs a command.", usagePath: command.path))
        }

        // 3. The command's own options and positionals.
        let options = command.options ?? [], positionals = command.positionals ?? []
        var values: [String: JSONValue] = [:]
        var found: [String] = []
        var warnings: [String] = []
        var j = 0
        var dashes = false
        let legacy = command.isLegacy
        func optionNamed(_ n: String) -> CliOption? { options.first { $0.name == n || ($0.legacyNames ?? []).contains(n) } }
        while j < afterPath.count {
            let w = afterPath[j]
            if !dashes, w == "--" { dashes = true; j += 1; continue }
            if !dashes, w.hasPrefix("-"), w != "-", !(Double(w) != nil) {
                var name = w.hasPrefix("--") ? String(w.dropFirst(2)) : String(w.dropFirst(1))
                var inline: String?
                if w.hasPrefix("--"), let eq = name.firstIndex(of: "=") { inline = String(name[name.index(after: eq)...]); name = String(name[..<eq]) }
                let opt = w.hasPrefix("--") ? optionNamed(name) : options.first { $0.short == name }
                guard let opt else {
                    if g.lenient || legacy {
                        if legacy && !g.lenient {
                            var line = "perch: warning: unknown option --\(name)"
                            if let s = V2Router.suggest(name, from: options.filter { !$0.isHidden }.map(\.name)) { line += " (did you mean --\(s)?)" }
                            warnings.append(line + ". It is ignored for now and will be an error in a later release.")
                        }
                        // The old tool took the next word as the value unless it was another flag.
                        if inline == nil, j + 1 < afterPath.count, !afterPath[j + 1].hasPrefix("--") { j += 1 }
                        j += 1; continue
                    }
                    var message = "unknown option \(w.hasPrefix("--") ? "--" : "-")\(name)"
                    var suggestion: String?
                    if let s = V2Router.suggest(name, from: options.filter { !$0.isHidden }.map(\.name) + CliGlobals.specs.map(\.name)) { message += " (did you mean --\(s)?)"; suggestion = s }
                    return .usage(CliUsageError(message, usagePath: command.path, suggestion: suggestion))
                }
                var text: String?
                if opt.type == "bool" { text = inline ?? "true" }
                else if let inline { text = inline }
                else if j + 1 < afterPath.count { j += 1; text = afterPath[j] }
                else { return .usage(CliUsageError("--\(opt.name) needs a value.", usagePath: command.path)) }
                switch coerce(text!, option: opt, legacy: legacy) {
                case .bad(let e): return .usage(CliUsageError(e, usagePath: command.path))
                case .ok(let v):
                    if opt.repeatable ?? false || opt.type == "list" {
                        var list = values[opt.name]?.asArray ?? []
                        if opt.type == "list", case .array(let items) = v { list += items } else { list.append(v) }
                        values[opt.name] = .array(list)
                    } else { values[opt.name] = v }
                }
                j += 1; continue
            }
            found.append(w); j += 1
        }
        if g.dryRun && !(command.dryRun ?? false) {
            return .usage(CliUsageError("--dry-run is not supported by this command (nothing would be previewed).", usagePath: command.path))
        }
        for opt in options where (opt.required ?? false) && values[opt.name] == nil {
            return .usage(CliUsageError("missing required option --\(opt.name).", usagePath: command.path))
        }
        for opt in options where values[opt.name] == nil { if let d = opt.default { values[opt.name] = d } }

        // Bind the plain words to the positionals.
        var bound: [String: String] = [:]
        var index = 0
        for p in positionals {
            if p.variadic ?? false {
                if index < found.count { bound[p.name] = found[index...].joined(separator: " "); index = found.count }
            } else if index < found.count { bound[p.name] = found[index]; index += 1 }
            let stoodIn = options.contains { $0.standsFor == p.name && values[$0.name] != nil }
            if bound[p.name] == nil, p.isRequired, !stoodIn { return .usage(CliUsageError("missing <\(p.name)>.", usagePath: command.path)) }
            if let allowed = p.enum, let v = bound[p.name], !allowed.contains(v) {
                var message = "<\(p.name)> is one of \(allowed.joined(separator: ", ")), not \"\(v)\"."
                if let s = V2Router.suggest(v, from: allowed) { message += " Did you mean \(s)?" }
                return .usage(CliUsageError(message, usagePath: command.path))
            }
        }
        if index < found.count {
            if legacy && !g.lenient { warnings.append("perch: warning: ignoring the extra word \"\(found[index])\". This will be an error in a later release.") }
            else if !g.lenient { return .usage(CliUsageError("unexpected argument \"\(found[index])\".", usagePath: command.path)) }
        }
        return .run(CliInvocation(command: command, positionals: bound, options: values, globals: g, warnings: warnings, rest: afterPath))
    }

    /// Flags typed between the words (`perch keep-awake --minutes 30 on`): the old tool took them, so this still does.
    static func legacyFallback(_ rest: [String], _ g: CliGlobals, _ table: CliTable) -> CliParsed? {
        guard let inv = Automation.fromArguments(rest.filter { $0 != "--" }), Automation.info(inv.command) != nil else { return nil }
        return .legacy(inv, globals: g, warnings: [])
    }

    enum CoerceResult { case ok(JSONValue), bad(String) }

    static func coerce(_ text: String, option opt: CliOption, legacy: Bool) -> CoerceResult {
        let name = "--\(opt.name)"
        switch opt.type {
        case "string", "path", "ref": return .ok(.string(text))
        case "int":
            guard let n = Int(text) else { return .bad("\(name) is a whole number, not \"\(text)\".") }
            if let e = range(name, Double(n), opt) { return .bad(e) }
            return .ok(.num(n))
        case "number":
            guard let n = Double(text) else {
                if legacy { return .ok(.string(text)) }          // the server says what is wrong, as it always did
                return .bad("\(name) is a number, not \"\(text)\".")
            }
            if !legacy, let e = range(name, n, opt) { return .bad(e) }
            return .ok(.number(n))
        case "bool":
            guard let b = Automation.parseBool(text) else { return .bad("\(name) is true or false (also on, off, yes, no, 1, 0), not \"\(text)\".") }
            return .ok(.bool(b))
        case "enum":
            let allowed = opt.enum ?? []
            guard allowed.contains(text) else {
                var m = "\(name) is one of \(allowed.joined(separator: ", ")), not \"\(text)\"."
                if let s = V2Router.suggest(text, from: allowed) { m += " Did you mean \(s)?" }
                return .bad(m)
            }
            return .ok(.string(text))
        case "duration":
            guard let ms = CliDuration.parse(text) else { return .bad("\(name) is a duration such as 30, 30s or 2m, not \"\(text)\".") }
            return .ok(.num(ms))
        case "list": return .ok(.array(text.split(separator: ",").map { .string(String($0).trimmingCharacters(in: .whitespaces)) }))
        default: return .ok(.string(text))
        }
    }

    private static func range(_ name: String, _ n: Double, _ opt: CliOption) -> String? {
        if let lo = opt.min, n < lo { return "\(name) must be at least \(fmt(lo))." }
        if let hi = opt.max, n > hi { return "\(name) must be at most \(fmt(hi))." }
        return nil
    }
    private static func fmt(_ n: Double) -> String { n == n.rounded() ? String(Int(n)) : String(n) }
}
