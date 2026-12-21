using System.Text;
using System.Text.Json.Nodes;
using Perch.Pointer.Core.V2;

namespace Perch.Pointer.Core.Cli;

/// <summary>Help text generated from the table (contract section 12.2): plain text at 80 columns, the same on every platform (Mac-only and Windows-only commands are tagged, never hidden).</summary>
public static class Help
{
    public const int Width = 80;

    /// <summary>The placeholder after an option in help: <c>&lt;n&gt;</c>, <c>&lt;text&gt;</c>, <c>&lt;a|b&gt;</c>; a bool flag has none.</summary>
    public static string TypeName(CliOption o) => o.Type switch
    {
        "bool" => "", "int" => "<n>", "number" => "<number>", "duration" => "<duration>", "path" => "<file>", "ref" => "<ref>", "list" => "<a,b>",
        "enum" => "<" + string.Join("|", o.Enum ?? Array.Empty<string>()) + ">", _ => "<text>",
    };

    public static string Wrap(string text, int width, string indent = "", string? firstIndent = null)
    {
        var sb = new StringBuilder();
        foreach (var para in text.Split('\n'))
        {
            var line = new StringBuilder(sb.Length == 0 ? firstIndent ?? indent : indent);
            var empty = true;
            foreach (var word in para.Split(' ', StringSplitOptions.RemoveEmptyEntries))
            {
                if (!empty && line.Length + 1 + word.Length > width) { sb.Append(line.ToString().TrimEnd()).Append('\n'); line.Clear().Append(indent); empty = true; }
                if (!empty) line.Append(' ');
                line.Append(word); empty = false;
            }
            sb.Append(line.ToString().TrimEnd()).Append('\n');
        }
        return sb.ToString().TrimEnd('\n') + "\n";
    }

    /// <summary>Two columns: a left cell, then the text wrapped at 80 under itself. A left cell wider than <paramref name="cap"/> sits on its own line.</summary>
    private static void Columns(StringBuilder sb, IReadOnlyList<(string Left, string Right)> rows, int indent, int cap, int minWidth = 0)
    {
        if (rows.Count == 0) return;
        var width = Math.Max(minWidth, Math.Min(cap, rows.Max(r => r.Left.Length)));
        var pad = new string(' ', indent);
        foreach (var (l, r) in rows)
        {
            if (r.Length == 0) { sb.Append(pad).Append(l).Append('\n'); continue; }
            var hang = new string(' ', indent + width + 2);
            if (l.Length > width) { sb.Append(pad).Append(l).Append('\n').Append(Wrap(r, Width, hang)); }
            else sb.Append(Wrap(r, Width, hang, pad + l.PadRight(width) + "  "));
        }
    }

    // ---- usage

    public static string UsageLine(CliCommand c)
    {
        var sb = new StringBuilder("perch ").Append(string.Join(" ", c.Path)).Append(" [options]");
        foreach (var o in c.Options.Where(o => o.Required && !o.Hidden)) { sb.Append(" --").Append(o.Name); var t = TypeName(o); if (t.Length > 0) sb.Append(' ').Append(t); }      // a required option is part of the usage, as on the Mac
        foreach (var p in c.Positionals)
        {
            var n = $"<{p.Name}>" + (p.Variadic ? "..." : "");
            sb.Append(' ').Append(p.Required ? n : "[" + n + "]");
        }
        return sb.ToString();
    }

    // ---- the global options, as every help lists them

    private const string GlobalLine = "Global options: --json, --envelope, --quiet, --timeout, --yes, --wait, --dry-run, --port, --host-file, --launch, --fuzzy, --exact, --lenient (see perch --help).";

    private static readonly (string Short, string Name, string Text)[] GlobalOptions =
    {
        ("", "--json", "Machine output: JSON instead of text"),
        ("", "--envelope", "Print the whole API envelope as JSON"),
        ("-q", "--quiet", "Print only ids (lists) or nothing (actions)"),
        ("", "--timeout <duration>", "Bound a request (default 15s) or a --wait (default 60s)"),
        ("-y", "--yes", "Confirm a destructive command"),
        ("-w", "--wait", "On a job command, follow the job to the end"),
        ("", "--dry-run", "Show what would change, change nothing"),
        ("", "--include-sensitive", "On exports, include sensitive content"),
        ("", "--port <n>", "Use this port instead of the one in automation.json"),
        ("", "--host-file <path>", "Use this automation.json (and the token beside it)"),
        ("", "--launch", "Start Perch first and wait up to 10 seconds"),
        ("", "--fuzzy", "Let a name match text it contains"),
        ("", "--exact", "Match whole names only (no prefixes)"),
        ("", "--lenient", "Accept and ignore unknown options (PERCH_LENIENT=1)"),
        ("", "--no-color", "No ANSI colour (also NO_COLOR)"),
        ("-h", "--help", "Show help"),
        ("-V", "--version", "Show the version"),
    };

    private static readonly Dictionary<int, string> ExitText = new()
    {
        [0] = "done", [1] = "general failure, or a job that finished partly", [2] = "usage: bad flags or missing arguments", [3] = "Perch is not running",
        [4] = "not authorised (the token was refused)", [5] = "validation failed (a value out of range or not allowed)", [6] = "permission denied (an OS permission or a tier forbids it)",
        [7] = "not available on this platform or build", [8] = "not found", [9] = "timed out (a job keeps running)", [10] = "conflict or busy", [11] = "the job was cancelled",
        [12] = "ambiguous: more than one item matches", [13] = "needs confirmation: run again with --yes",
    };

    private static void ExitCodes(StringBuilder sb, IEnumerable<int> codes)
    {
        sb.Append("\nExit codes:\n");
        foreach (var code in codes.Distinct().OrderBy(x => x)) sb.Append($"  {code}  {ExitText[code]}\n");
    }

    private static string Tags(CliCommand c) => c.Tags;

    // ---- a command

    public static string ForCommand(CliTable table, CliCommand c)
    {
        var sb = new StringBuilder();
        sb.Append(Wrap($"perch {c.Name}: {c.Summary}", Width));
        sb.Append("\nUsage:\n  ").Append(UsageLine(c)).Append('\n');
        if (c.Description != null) sb.Append('\n').Append(Wrap(c.Description, Width));
        if (Tags(c).Length > 0) sb.Append('\n').Append(Tags(c)).Append('\n');
        if (table.HasChildren(c.Path))          // a command that also has commands below it (perch action <id> and perch action list, perch macro <name> and perch macro list)
        {
            sb.Append("\nCommands:\n");
            Columns(sb, table.Children(c.Path).Select(k => (k.Path[^1], k.Summary + (Tags(k).Length > 0 ? " " + Tags(k) : ""))).ToList(), 2, 99, 8);
        }
        if (c.Positionals.Count > 0)
        {
            sb.Append("\nArguments:\n");
            Columns(sb, c.Positionals.Select(p => ($"<{p.Name}>" + (p.Variadic ? "..." : ""), Describe(p))).ToList(), 2, 26);
        }
        var rows = c.ShownOptions.Select(o => ((o.Short != null ? $"-{o.Short}, " : "    ") + $"--{o.Name} {TypeName(o)}".TrimEnd(), Describe(o, c.LegacyJson))).ToList();
        if (rows.Count > 0)
        {
            sb.Append("\nOptions:\n");
            Columns(sb, rows.Select(r => ("  " + r.Item1, r.Item2)).ToList(), 0, 32, 0);
        }
        if (c.Async || c.DryRun || c.Tier == Tier.Destructive || c.Confirm)
        {
            var extras = new List<string>();
            if (c.Async) extras.Add("--wait follows the job to the end");
            if (c.DryRun) extras.Add("--dry-run shows what would change");
            if (c.Tier == Tier.Destructive || c.Confirm) extras.Add("--yes confirms (asked on a terminal otherwise)");
            sb.Append('\n').Append(Wrap("Also: " + string.Join("; ", extras) + ".", Width));
        }
        sb.Append('\n').Append(Wrap(GlobalLine, Width));
        if (c.Examples.Count > 0)
        {
            sb.Append("\nExamples:\n");
            foreach (var e in c.Examples) { sb.Append("  ").Append(e.Command).Append('\n'); if (e.Description.Length > 0) sb.Append("      ").Append(e.Description).Append('\n'); }
        }
        var codes = new List<int> { 0, 2, 3, 4 };
        if (c.Request != null) { codes.AddRange(new[] { 1, 6, 8 }); if (c.Request.RpcCommand != null) codes.Add(5); }
        if (c.Async) codes.AddRange(new[] { 1, 9, 11 });
        if (c.Tier == Tier.Destructive || c.Confirm) codes.Add(13);
        codes.AddRange(c.ExitCodes);
        ExitCodes(sb, codes);
        return sb.ToString();
    }

    private static string Describe(CliPositional p)
    {
        var text = p.Description ?? "";
        if (p.Enum != null) text += (text.Length > 0 ? " " : "") + "One of: " + string.Join(", ", p.Enum) + ".";
        if (!p.Required) text += (text.Length > 0 ? " " : "") + "Optional.";
        return text;
    }

    private static string Describe(CliOption o, bool legacy)
    {
        var d = o.Description ?? "";
        static string N(double v) => v == Math.Round(v) ? ((long)v).ToString(System.Globalization.CultureInfo.InvariantCulture) : v.ToString("R", System.Globalization.CultureInfo.InvariantCulture);
        if (!legacy && o.Min != null && o.Max != null) d += $" ({N(o.Min.Value)} to {N(o.Max.Value)})";
        else if (!legacy && o.Min != null) d += $" (at least {N(o.Min.Value)})";
        if (o.Default != null)
        {
            var v = o.Default;
            var t = v is System.Text.Json.Nodes.JsonValue jv && jv.TryGetValue<string>(out var str) ? str
                : v is System.Text.Json.Nodes.JsonValue jb && jb.TryGetValue<bool>(out var b) ? (b ? "true" : "false")
                : v is System.Text.Json.Nodes.JsonValue jn && jn.TryGetValue<double>(out var dd) ? N(dd) : null;
            if (t != null) d += $" (default {t})";
        }
        if (o.Repeatable) d += " Can be repeated.";
        return d;
    }

    // ---- a group

    public static string ForGroup(CliTable table, IReadOnlyList<string> path)
    {
        var sb = new StringBuilder();
        var self = table.Find(path);
        sb.Append(Wrap($"perch {string.Join(" ", path)}: {self?.Summary ?? "commands"}", Width));
        sb.Append("\nUsage:\n  perch ").Append(string.Join(" ", path)).Append(" <command> [options]\n");
        if (self?.Description != null) sb.Append('\n').Append(Wrap(self.Description, Width));
        // A group's own tier and platform, as the Mac's CliHelp.command shows them ("[Mac only]" on the teleprompter, say).
        if (self != null && Tags(self) is { Length: > 0 } groupTags) sb.Append('\n').Append(groupTags).Append('\n');
        sb.Append("\nCommands:\n");
        var rows = table.Children(path).Select(c => (c.Path[^1], c.Summary + (Tags(c).Length > 0 ? " " + Tags(c) : ""))).ToList();
        Columns(sb, rows, 2, 99, 8);
        sb.Append('\n').Append(Wrap(GlobalLine, Width));
        ExitCodes(sb, new[] { 0, 2, 3, 4 });
        return sb.ToString();
    }

    // ---- the top

    public static string Global(CliTable table)
    {
        var sb = new StringBuilder();
        sb.Append("perch: control a running Perch from a terminal\n\nUsage:\n  perch <command> [options]\n  perch <command> --help\n  perch help <command or topic>\n\nCommands:\n");
        var tops = table.Commands.Where(c => c.Path.Count == 1).ToList();
        Columns(sb, tops.Select(c => (c.Path[0], c.Summary + (Tags(c).Length > 0 ? " " + Tags(c) : ""))).ToList(), 2, 99);
        sb.Append("\nGlobal options:\n");
        Columns(sb, GlobalOptions.Select(g => ("  " + (g.Short.Length > 0 ? g.Short + ", " : "    ") + g.Name, g.Text)).ToList(), 0, 99);
        sb.Append("\nTopics (perch help <topic>):\n").Append(Wrap(string.Join(", ", TopicNames), Width, "  ", "  "));
        sb.Append('\n').Append(Wrap("Exit codes: 0 done, 2 usage, 3 Perch is not running, 4 not authorised. See perch help exit-codes.", Width));
        return sb.ToString();
    }

    // ---- topics

    public static readonly IReadOnlyList<string> TopicNames = new[] { "ids", "tiers", "jobs", "json", "event-stream", "scripting", "exit-codes", "automation", "settings" };

    public static string? Topic(string name)
    {
        switch (name)
        {
            case "exit-codes":
                return "Exit codes\n\n" + string.Concat(ExitText.OrderBy(kv => kv.Key).Select(kv => ($"  {kv.Key}").PadRight(5) + kv.Value + "\n")) + "\n"
                    + Wrap("Exit 1 is also used when a job finished with some items failed. Codes 3 and 4 keep the meaning they have always had.", Width);
            case "ids":
                return Wrap("Names and ids\n\nEvery workspace, macro, device and job has an id that never changes and (mostly) a name that can. Wherever perch wants a reference you can give either. It looks for, in order: " +
                    "an exact id, an exact name (ignoring case), then a name that starts with what you typed. The first step that finds anything wins; if it finds several the answer is ambiguous (exit 12) " +
                    "and lists them. --fuzzy adds a last step that matches any part of a name; --exact stops after the exact name. Quote names that hold spaces.\n\nDevices use their existing ids (istPro, mxMaster3S, trackpad, kbd-<vid>-<pid>, usb-<vid>-<pid> for one nobody registered). Windows are w<number>. Jobs are j_ and 32 hex digits.", Width);
            case "tiers":
                return Wrap("Permission tiers\n\nsafe: harmless toggles and reads. Anyone with the token, links and shortcuts may run them.\nguarded: can run things, launch things, send keystrokes, write hardware or move data off the computer. Needs the token. A perch:// link may run one only when Let links run any command is on.\n" +
                    "destructive: deletes, resets, forgets and restores. Token only, never a link or shortcut, and it must be confirmed: perch asks (when you are at a terminal) or needs --yes. Without it the command prints what it would do and exits 13.\n\nperch help <command> shows a command's tier as [guarded] or [destructive].", Width);
            case "jobs":
                return Wrap("Jobs\n\nA command that can take more than a few seconds (running a workspace or a macro, a backup, a sync) starts a job and prints \"Accepted job j_...\". The command returns at once with exit 0. " +
                    "Add --wait to follow it: progress goes to stderr, the per-item results to stdout, and the exit code says how it went (0 ok, 1 partial, 9 timed out, 11 cancelled, otherwise the code of its error). --timeout bounds the wait (60 seconds by default); the job keeps running if it runs out.\n\n" +
                    "perch job list | show <id> | wait <id> | cancel <id>. Cancelling is cooperative: steps already done stay done. Jobs live only in memory: the last 100 finished ones are kept, for an hour.", Width);
            case "event-stream":
                return Wrap("Events\n\nperch events follows what happens in Perch and prints one line per event: a feature switching (feature.changed), a job moving (job.updated), a device coming or going (device.connected, device.disconnected), a mouse set up, renamed or forgotten (device.changed), a button binding added, changed, removed or moved (binding.changed), displays changing (display.changed), settings, workspaces and macros changing (setting.changed, workspace.changed, macro.changed), the Home list (home.changed), sync moving between idle, syncing and error (sync.changed) and a backup file being written (backup.created). --filter (or --types) takes names or prefixes with a star, for example job.updated,device.*. --since N replays events after that number (Perch keeps the last 500; if it has forgotten them it says events were lost: read the state again). --count N stops after N events and --timeout 30s after that long, with exit 0. --json prints one event object per line. A dropped connection is retried up to five times from the last event; Perch quitting ends the command with exit 3.", Width);
            case "scripting":
                return Wrap("Scripting\n\nEvery command exits 0 when it worked and by the table in perch help exit-codes when it did not, so a script can use if, && and ||. Use --json (or --envelope) and a JSON tool such as jq to read results. Names can change but ids do not, so keep the id from a list (--quiet prints only ids). Anything that takes time is a job: add --wait and use the exit code, or keep the job id and run perch job wait <id> later. A command that changes things asks for --yes when it is destructive; without a terminal it never waits for an answer. To react to something, run perch events --filter job.updated --json and read the lines. Point at a scratch copy of Perch with PERCH_AUTOMATION_DIR. perch doctor says what is wrong when nothing works; perch log tail shows the end of Perch's own log with secrets taken out.", Width);
            case "json":
                return Wrap("Machine output\n\nNew commands: --json prints the reply's data as one JSON document; --envelope prints the whole envelope {ok, data|error, meta}. On an error --json prints the error object to stdout and the exit code is set as usual.\n\n" +
                    "The older commands (perch focus-dim toggle, set, get, action, macro, workspace run, state, commands) keep their old --json output exactly: {\"ok\":true,\"message\":\"...\",\"value\":...,\"state\":{...}} or {\"ok\":false,\"error\":\"...\"}, with an added \"code\" on errors. Give one of them --envelope, --wait or --dry-run and it prints the envelope instead.\n\n" +
                    "perch events --json prints one event object per line.", Width);
            case "automation":
                return Wrap("How perch reaches Perch\n\nPerch writes automation.json (port, token, process id) in its data folder while it runs (Mac: ~/Library/Application Support/TrackballRemapper, Windows: %APPDATA%\\Perch). The tool reads it, checks the process is alive, pings, and sends the token. If the token is refused it reads the file once more (Perch may have restarted). " +
                    "Exit 3 means Perch is not running (--launch starts it); exit 4 means the token was refused. PERCH_AUTOMATION_DIR or --host-file points at another folder; --port overrides the port.\n\nperch doctor checks every step and says what to fix.", Width);
            case "settings":
                return Wrap("Settings\n\nperch setting list shows every setting with its type and tier, and with --values what it is now. Keys are the same on the Mac and Windows: ring.diameter, keepAwake.lowBatteryPercent, device.dpi, computer.sync.folder. perch setting describe <key> shows the allowed values and the default; get prints the value; set <key> <value> changes it (a value outside the range is refused, not trimmed); reset, reset-section and reset-all put defaults back; validate and apply take a JSON file of changes (apply is all or nothing); diff lists what is not at its default; export and import move settings as a file. A mouse can keep its own copy of the gate, effects, pointerSpeed and scroll settings: add --device <id>. Settings that write a device (device.dpi and others) run in the background and print a job. Secrets (the sync password and headers, the backup passphrase, the automation token) are never shown or set here, and the automation switches (Allow automation, links, links run any command) can be read but not changed. perch set <key> <value> and perch get <key> still work with the ten settings automation has always had (scroll.direction, scroll.smooth, pointer.slowFactor, keep-awake.allowScreenSaver, focus-dim.mode, focus-dim.strength, keystrokes.showKeys, keystrokes.sound, keystrokes.volume, keystrokes.returnBell), which are also aliases of the canonical keys.", Width);
            case "profile":
                return Wrap("Profiles\n\nPerch has no profile switching. Which bindings apply is decided automatically by the device and the front app, and the only global switch is Pause (perch perch pause, resume or toggle). So there is no perch profile use command. " +
                    "perch capabilities lists profileSwitching as not available, with this reason. perch profile active says which device and app Perch is choosing bindings for, and which profiles apply.", Width);
        }
        return null;
    }
}
