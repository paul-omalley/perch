using System.Globalization;
using System.Text;
using System.Text.Json.Nodes;
using Perch.Pointer.Core.V2;

namespace Perch.Pointer.Core.Cli;

/// <summary>The global flags (contract section 12.2), accepted before or after the command words.</summary>
public sealed class GlobalFlags
{
    public bool Json, Envelope, Quiet, Yes, Wait, DryRun, IncludeSensitive, Launch, Fuzzy, Exact, Lenient, NoColor, Help, Version;
    public TimeSpan? Timeout;
    public int? Port;
    public string? HostFile;
}

/// <summary>A usage mistake. <c>Usage</c> is the command whose usage line follows the message; <c>TopLevel</c> points at "perch --help" instead; with neither, only the message is printed.</summary>
public sealed record ParseError(string Message, string? Hint = null, CliCommand? Usage = null, string? Suggestion = null, bool TopLevel = false);

public sealed class ParsedCommand
{
    public CliCommand? Command { get; set; }
    public GlobalFlags Flags { get; } = new();
    /// <summary>Positionals by name (a variadic one holds its words joined with one space).</summary>
    public Dictionary<string, string> Positionals { get; } = new(StringComparer.Ordinal);
    /// <summary>Options by canonical name, converted to their declared type. A repeatable option holds an array.</summary>
    public Dictionary<string, JsonNode?> Options { get; } = new(StringComparer.Ordinal);
    /// <summary>The raw text of options and positionals in the order given (legacy forms coerce these loosely).</summary>
    public List<string> Warnings { get; } = new();
    public ParseError? Error { get; set; }
    /// <summary>For help: the command words that were given (even when they named only a group or nothing).</summary>
    public List<string> Words { get; } = new();
    /// <summary>The unmatched words after a group name (an unknown subcommand).</summary>
    public string? UnknownWord { get; set; }
}

/// <summary>Parses the words typed after <c>perch</c> against the table: global flags anywhere, the longest matching command path, typed options, strict unknown flags.</summary>
public static class Parser
{
    private static readonly string[] GlobalNames =
        { "json", "envelope", "quiet", "timeout", "yes", "wait", "dry-run", "include-sensitive", "port", "host-file", "launch", "fuzzy", "exact", "lenient", "no-color", "help", "version" };

    public static ParsedCommand Parse(IReadOnlyList<string> argv, CliTable table)
    {
        var result = new ParsedCommand();
        var f = result.Flags;
        var args = argv.ToList();
        if (args.Count == 1 && args[0].Contains(' ') && !args[0].StartsWith('-')) args = ShellSplit(args[0]);   // Shortcuts passes "focus-dim toggle" as one argument

        // Phase A: the global flags, wherever they are. Everything after -- is literal.
        var rest = new List<(string Text, bool Literal)>();
        for (var i = 0; i < args.Count; i++)
        {
            var a = args[i];
            if (a == "--") { for (var j = i + 1; j < args.Count; j++) rest.Add((args[j], true)); break; }
            if (!a.StartsWith('-') || a == "-") { rest.Add((a, false)); continue; }
            var eq = a.StartsWith("--", StringComparison.Ordinal) ? a.IndexOf('=') : -1;
            var name = a.StartsWith("--", StringComparison.Ordinal) ? (eq >= 0 ? a[2..eq] : a[2..]) : a;
            string? Value()
            {
                if (eq >= 0) return a[(eq + 1)..];
                if (i + 1 < args.Count) return args[++i];
                return null;
            }
            switch (name)
            {
                case "json": f.Json = true; break;
                case "envelope": f.Envelope = true; break;
                case "quiet": case "-q": f.Quiet = true; break;
                case "yes": case "-y": f.Yes = true; break;
                case "wait": case "-w": f.Wait = true; break;
                case "dry-run": f.DryRun = true; break;
                case "include-sensitive": f.IncludeSensitive = true; break;
                case "launch": f.Launch = true; break;
                case "fuzzy": f.Fuzzy = true; break;
                case "exact": f.Exact = true; break;
                case "lenient": f.Lenient = true; break;
                case "no-color": f.NoColor = true; break;
                case "help": case "-h": f.Help = true; break;
                case "version": case "-V": f.Version = true; break;
                case "timeout":
                {
                    var v = Value();
                    if (v == null) { result.Error = new ParseError("--timeout needs a value."); return result; }
                    if (!Duration.TryParse(v, out var d)) { result.Error = new ParseError($"--timeout is a duration such as 30, 30s or 2m, not \"{v}\"."); return result; }
                    f.Timeout = d; break;
                }
                case "port":
                {
                    var v = Value();
                    if (v == null) { result.Error = new ParseError("--port needs a value."); return result; }
                    if (!int.TryParse(v, NumberStyles.Integer, CultureInfo.InvariantCulture, out var port) || port is < 1 or > 65535) { result.Error = new ParseError($"--port is a number from 1 to 65535, not \"{v}\"."); return result; }
                    f.Port = port; break;
                }
                case "host-file":
                {
                    var v = Value();
                    if (v == null) { result.Error = new ParseError("--host-file needs a value."); return result; }
                    f.HostFile = v; break;
                }
                default: rest.Add((a, false)); break;
            }
        }

        // Phase B: find the command. It starts at the first plain word that begins a known command.
        var tops = new HashSet<string>(table.TopWords, StringComparer.Ordinal);
        foreach (var c in table.Commands) foreach (var a in c.Aliases) if (a.Count > 0) tops.Add(a[0]);      // an alias such as "settings list" starts a command too
        var start = -1;
        for (var i = 0; i < rest.Count; i++)
            if (!rest[i].Text.StartsWith('-') && tops.Contains(rest[i].Text)) { start = i; break; }
        if (start < 0)
        {
            var first = rest.FirstOrDefault(t => !t.Text.StartsWith('-') || t.Literal || t.Text == "-");
            if (first.Text == null)
            {
                if (rest.Count > 0 && !f.Help && !f.Version) { result.Error = new ParseError($"unknown option {rest[0].Text}", null, null, null, true); }
                return result;                // nothing at all: top-level help
            }
            var suggestion = Router.Closest(first.Text, tops);
            result.Error = new ParseError($"unknown command \"{first.Text}\"{(suggestion != null ? $" (did you mean {suggestion}?)" : "")}", null, null, suggestion, true);
            return result;
        }

        bool IsGroup(CliCommand c) => c.IsGroup || (c.Request == null && table.HasChildren(c.Path));
        var consumed = new HashSet<int>();
        var path = new List<string>();
        CliCommand? best = null; var bestLen = 0;
        var firstWord = rest[start].Text;
        // Walk the tokens: a plain word that extends the path is a command word; an option (and its value, when it takes one) is skipped over, so
        // "keep-awake --minutes 10 on" is "keep-awake on --minutes 10". The first word that is not part of any command ends the walk.
        for (var i = start; i < rest.Count && path.Count < 3; i++)
        {
            var (text, literal) = rest[i];
            if (!literal && text.StartsWith('-'))
            {
                if (text.StartsWith("--", StringComparison.Ordinal) && !text.Contains('='))
                {
                    var optName = text[2..];
                    var takesValue = table.Commands.Where(c => c.Path.Count > path.Count && c.Path.Take(path.Count).SequenceEqual(path, StringComparer.Ordinal))
                        .SelectMany(c => c.Options).FirstOrDefault(o => o.AllNames.Contains(optName)) is { Type: not "bool" };
                    if (takesValue && i + 1 < rest.Count) i++;
                }
                continue;
            }
            path.Add(text); consumed.Add(i);
            if (table.Find(path) is { } hit && !IsGroup(hit)) { best = hit; bestLen = path.Count; }
            else if (!table.HasChildren(path)) { path.RemoveAt(path.Count - 1); consumed.Remove(i); break; }
        }
        // A group name alone ("perch job") has no command of its own.
        if (best == null)
        {
            var groupPath = path.Count > 0 ? new List<string>(path) : new List<string> { firstWord };         // a group can sit below a group (keyboard macro)
            result.Words.AddRange(groupPath);
            if (table.Find(groupPath) is { } g && (IsGroup(g) || table.HasChildren(groupPath)))
            {
                var nextAt = start + groupPath.Count;
                var next = nextAt < rest.Count && !rest[nextAt].Text.StartsWith('-') ? rest[nextAt].Text : null;
                if (next != null)
                {
                    var sug = Router.Closest(next, table.Children(groupPath).Select(c => c.Path[^1]));
                    result.Error = new ParseError($"unknown command \"{string.Join(" ", groupPath)} {next}\"{(sug != null ? $" (did you mean {string.Join(" ", groupPath)} {sug}?)" : "")}", null, g, sug);
                    result.UnknownWord = next;
                }
                else if (!f.Help) result.Error = new ParseError($"{string.Join(" ", groupPath)} needs a command.", null, g);
                return result;           // help for the group
            }
        }
        if (best == null) { result.Error = new ParseError($"unknown command \"{firstWord}\"", null, null, null, true); return result; }
        result.Command = best; result.Words.AddRange(best.Path);

        if (f.Help) return result;            // --help wins over everything else typed after the command

        // Phase C: options and positionals of the command.
        var lenient = best.Loose || f.Lenient;
        var options = best.Options;
        var positionalValues = new List<string>();
        for (var i = 0; i < rest.Count; i++)
        {
            if (consumed.Contains(i)) continue;
            var (text, literal) = rest[i];
            if (literal || !text.StartsWith('-') || text == "-") { positionalValues.Add(text); continue; }
            string name; string? inline = null;
            if (text.StartsWith("--", StringComparison.Ordinal))
            {
                var eq = text.IndexOf('=');
                name = eq >= 0 ? text[2..eq] : text[2..];
                if (eq >= 0) inline = text[(eq + 1)..];
            }
            else { name = text[1..]; }
            var opt = text.StartsWith("--", StringComparison.Ordinal) ? options.FirstOrDefault(o => o.AllNames.Contains(name)) : options.FirstOrDefault(o => o.Short == name);
            if (opt == null)
            {
                // A negative number is a value, not a flag, when a number option is waiting (handled below when the option consumes it).
                var sug = Router.Closest(name, options.SelectMany(o => o.AllNames).Concat(GlobalNames));
                var shown = text.StartsWith("--", StringComparison.Ordinal) ? "--" + name : "-" + name;
                if (lenient)
                {
                    if (!f.Lenient) result.Warnings.Add($"unknown option {shown}{(sug != null ? $" (did you mean --{sug}?)" : "")}. It is ignored for now and will be an error in a later release.");
                    if (inline == null && i + 1 < rest.Count && !rest[i + 1].Text.StartsWith("--", StringComparison.Ordinal)) i++;      // the old tool took the next word as its value
                    continue;
                }
                if (name is "dry-run" or "wait") continue;
                result.Error = new ParseError($"unknown option {shown}{(sug != null ? $" (did you mean --{sug}?)" : "")}", null, best, sug);
                return result;
            }
            // value
            string? raw = inline;
            var type = opt.Type;
            if (raw == null)
            {
                if (type == "bool")
                {
                    if (i + 1 < rest.Count && !best.Legacy && Automation.ParseBool(rest[i + 1].Text) != null && !rest[i + 1].Text.StartsWith('-')) raw = rest[++i].Text;
                    else raw = "true";
                }
                else if (best.Legacy)
                {
                    if (i + 1 < rest.Count) raw = rest[++i].Text; else { result.Error = new ParseError($"--{opt.Name} needs a value.", null, best); return result; }
                }
                else
                {
                    if (i + 1 < rest.Count && (!rest[i + 1].Text.StartsWith('-') || rest[i + 1].Literal || rest[i + 1].Text == "-" || (type is "int" or "number" && double.TryParse(rest[i + 1].Text, NumberStyles.Float, CultureInfo.InvariantCulture, out _)))) raw = rest[++i].Text;
                    else { result.Error = new ParseError($"--{opt.Name} needs a value.", null, best); return result; }
                }
            }
            if (best.Legacy)
            {
                result.Options[opt.Name] = JsonValue.Create(raw);        // legacy values stay text here; the runner coerces them as the old tool did
                continue;
            }
            var (node, err) = Convert(opt, raw);
            if (err != null) { result.Error = new ParseError(err, null, best); return result; }
            if (opt.Repeatable)
            {
                var arr = result.Options.TryGetValue(opt.Name, out var existing) && existing is JsonArray ea ? ea : new JsonArray();
                arr.Add(node); result.Options[opt.Name] = arr;
            }
            else result.Options[opt.Name] = node;
        }

        // positionals
        var pos = best.Positionals;
        var pi = 0;
        foreach (var p in pos)
        {
            if (p.Variadic)
            {
                if (pi < positionalValues.Count) { result.Positionals[p.Name] = string.Join(" ", positionalValues.Skip(pi)); pi = positionalValues.Count; }
                continue;
            }
            if (pi < positionalValues.Count) result.Positionals[p.Name] = positionalValues[pi++];
        }
        if (pi < positionalValues.Count)
        {
            var extra = string.Join(" ", positionalValues.Skip(pi));
            if (lenient) { if (!f.Lenient) result.Warnings.Add($"ignoring the extra word \"{extra}\". This will be an error in a later release."); }
            else { result.Error = new ParseError($"unexpected argument \"{extra}\".", null, best); return result; }
        }
        foreach (var p in pos)
        {
            if (result.Positionals.TryGetValue(p.Name, out var value))
            {
                if (p.Type == "enum" && p.Enum != null)
                {
                    if (!p.Enum.Contains(value, StringComparer.Ordinal))
                    {
                        var near = Router.Closest(value, p.Enum);
                        result.Error = new ParseError($"<{p.Name}> is one of {string.Join(", ", p.Enum)}, not \"{value}\"." + (near != null ? $" Did you mean {near}?" : ""), null, best);
                        return result;
                    }
                }
            }
            else if (p.Required && !f.Help && !best.StandIns.Any(result.Options.ContainsKey)) { result.Error = new ParseError($"missing <{p.Name}>.", null, best); return result; }
        }
        foreach (var o in options)
            if (!result.Options.ContainsKey(o.Name) && o.Default != null) result.Options[o.Name] = o.Default.DeepClone();       // an option the table gives a default (--on-conflict skip)
        foreach (var o in options)
            if (o.Required && !result.Options.ContainsKey(o.Name) && !f.Help) { result.Error = new ParseError($"missing required option --{o.Name}.", null, best); return result; }
        if (f.DryRun && !best.DryRun && !f.Help) { result.Error = new ParseError("--dry-run is not supported by this command (nothing would be previewed).", null, best); return result; }
        foreach (var o in options)
            if (!result.Options.ContainsKey(o.Name) && o.Default != null) result.Options[o.Name] = o.Default.DeepClone();
        return result;
    }

    /// <summary>The ", did you mean --x?" tail for an unknown flag.</summary>
    private static string DidYouMean(string text, IEnumerable<string> names)
    {
        var s = Router.Closest(text.Split('=')[0], names);
        return s != null ? $" (did you mean {s}?)" : "";
    }

    /// <summary>One option value converted by its declared type: int, number, bool, duration (to milliseconds), enum, list; text for the rest.</summary>
    public static (JsonNode? Value, string? Error) Convert(CliOption o, string raw)
    {
        var name = "--" + o.Name;
        string? Range(double n)
        {
            if (o.Min is { } lo && n < lo) return $"{name} must be at least {Num(lo)}.";
            if (o.Max is { } hi && n > hi) return $"{name} must be at most {Num(hi)}.";
            return null;
        }
        switch (o.Type)
        {
            case "int":
                if (!long.TryParse(raw, NumberStyles.Integer, CultureInfo.InvariantCulture, out var n)) return (null, $"{name} is a whole number, not \"{raw}\".");
                if (Range(n) is { } e1) return (null, e1);
                return (JsonValue.Create(n), null);
            case "number":
                if (!double.TryParse(raw, NumberStyles.Float, CultureInfo.InvariantCulture, out var d) || double.IsNaN(d) || double.IsInfinity(d)) return (null, $"{name} is a number, not \"{raw}\".");
                if (Range(d) is { } e2) return (null, e2);
                return (JsonValue.Create(d), null);
            case "bool":
                return Automation.ParseBool(raw) is { } b ? (JsonValue.Create(b), null) : (null, $"{name} is true or false (also on, off, yes, no, 1, 0), not \"{raw}\".");
            case "duration":
                return Duration.TryParse(raw, out var dur) ? (JsonValue.Create((long)dur.TotalMilliseconds), null) : (null, $"{name} is a duration such as 30, 30s or 2m, not \"{raw}\".");
            case "enum":
            {
                var allowed = o.Enum ?? Array.Empty<string>();
                if (allowed.Contains(raw, StringComparer.Ordinal)) return (JsonValue.Create(raw), null);
                var near = Router.Closest(raw, allowed);
                return (null, $"{name} is one of {string.Join(", ", allowed)}, not \"{raw}\"." + (near != null ? $" Did you mean {near}?" : ""));
            }
            case "list":
                return (new JsonArray(raw.Split(',', StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries).Select(x => (JsonNode?)JsonValue.Create(x)).ToArray()), null);
            default:
                return (JsonValue.Create(raw), null);
        }
    }

    private static string Num(double v) => v == Math.Round(v) ? ((long)v).ToString(CultureInfo.InvariantCulture) : v.ToString(CultureInfo.InvariantCulture);

    private static string TypeText(CliOption o) => o.Type switch { "int" => "a whole number", "number" => "a number", "bool" => "true or false", "duration" => "a duration", _ => "text" };

    /// <summary>Split a line like a shell does: spaces separate words, quotes group them.</summary>
    public static List<string> ShellSplit(string line)
    {
        var words = new List<string>(); var cur = new StringBuilder(); char quote = '\0'; var any = false;
        foreach (var ch in line)
        {
            if (quote != '\0') { if (ch == quote) quote = '\0'; else cur.Append(ch); }
            else if (ch is '"' or '\'') { quote = ch; any = true; }
            else if (char.IsWhiteSpace(ch)) { if (cur.Length > 0 || any) { words.Add(cur.ToString()); cur.Clear(); any = false; } }
            else cur.Append(ch);
        }
        if (cur.Length > 0 || any) words.Add(cur.ToString());
        return words;
    }
}

/// <summary>Durations as the CLI accepts them: <c>30</c> (seconds), <c>30s</c>, <c>2m</c>, <c>1h</c>, <c>500ms</c>.</summary>
public static class Duration
{
    public static bool TryParse(string? text, out TimeSpan value)
    {
        value = default;
        if (string.IsNullOrWhiteSpace(text)) return false;
        var t = text.Trim().ToLowerInvariant();
        double scale = 1000; var digits = t;
        if (t.EndsWith("ms", StringComparison.Ordinal)) { scale = 1; digits = t[..^2]; }
        else if (t.EndsWith('s')) { digits = t[..^1]; }
        else if (t.EndsWith('m')) { scale = 60_000; digits = t[..^1]; }
        else if (t.EndsWith('h')) { scale = 3_600_000; digits = t[..^1]; }
        if (!double.TryParse(digits, NumberStyles.Float, CultureInfo.InvariantCulture, out var n) || n < 0 || double.IsNaN(n) || double.IsInfinity(n) || n * scale > 7 * 24 * 3_600_000.0) return false;
        value = TimeSpan.FromMilliseconds(n * scale);
        return true;
    }
}
