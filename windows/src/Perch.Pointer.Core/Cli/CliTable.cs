using System.Reflection;
using System.Text.Json;
using System.Text.Json.Nodes;
using Perch.Pointer.Core.V2;

namespace Perch.Pointer.Core.Cli;

// The perch tool's command table (contract section 12.1). One entry per command, in the shape of docs/schemas/cli-command.schema.json. The parser, the help,
// `perch schema` and the completion scripts all come from this table, so a command is added by adding one JSON entry (docs/schemas/cli/<area>.json).

public sealed record CliPositional(string Name, string Type, string? Ref = null, IReadOnlyList<string>? Enum = null, bool Required = true, bool Variadic = false, string? Description = null);

public sealed record CliOption(string Name, string Type, string? Short = null, string? Ref = null, IReadOnlyList<string>? Enum = null, double? Min = null, double? Max = null,
    JsonNode? Default = null, bool Required = false, bool Repeatable = false, string? Description = null, IReadOnlyList<string>? LegacyNames = null,
    bool Hidden = false, string? StandsFor = null)
{
    public IReadOnlyList<string> AllNames => new[] { Name }.Concat(LegacyNames ?? Array.Empty<string>()).ToArray();
}

public sealed record CliRequest(string Method, string Route, IReadOnlyDictionary<string, string> Query, IReadOnlyDictionary<string, string> Body, string? BodyFromFile, string? RpcCommand);

public sealed record CliColumn(string Header, string Path, int? Width = null);

public sealed record CliOutput(string Kind = "message", string? ItemsPath = null, IReadOnlyList<CliColumn>? Columns = null, string? QuietPath = null);

public sealed record CliExample(string Command, string Description);

public sealed record CliCommand(
    IReadOnlyList<string> Path, string Summary, string? Description, string Area, IReadOnlyList<CliPositional> Positionals, IReadOnlyList<CliOption> Options,
    CliRequest? Request, Tier Tier, bool Async, bool DryRun, bool Confirm, IReadOnlyList<string> Platforms, CliOutput Output, bool LegacyJson,
    IReadOnlyList<IReadOnlyList<string>> Aliases, IReadOnlyList<CliExample> Examples, IReadOnlyList<int> ExitCodes)
{
    /// <summary>A row of the old syntax that runs a legacy RPC command (perch keep-awake on, perch set ...): values coerce loosely.</summary>
    public bool Legacy { get; init; }
    /// <summary>The old forms (these rows and ping, state and commands): unknown options warn for one release instead of failing (contract open question 4).</summary>
    public bool Loose => Legacy || LegacyJson;
    /// <summary>Options that stand in for a required word (workspace run --name or --id): the table says so with <c>standsFor</c>.</summary>
    public IReadOnlyList<string> StandIns => Options.Where(o => o.StandsFor != null).Select(o => o.Name).ToArray();
    public IEnumerable<CliOption> ShownOptions => Options.Where(o => !o.Hidden);
    public string Name => string.Join(" ", Path);
    public bool IsGroup { get; init; }
    public string Tags
    {
        get
        {
            var tags = new List<string>();
            if (Tier == Tier.Guarded) tags.Add("[guarded]");
            if (Tier == Tier.Destructive) tags.Add("[destructive]");
            if (!Platforms.Contains("windows")) tags.Add("[Mac only]");
            else if (!Platforms.Contains("mac")) tags.Add("[Windows only]");
            return string.Join(" ", tags);
        }
    }

    /// <summary>The row as it was written in docs/schemas/cli (before the tool filled anything in).</summary>
    public JsonObject? Source { get; init; }

    /// <summary>
    /// The row for <c>perch schema</c>: the table entry as written, with the same additions the generator makes (the area, <c>confirm</c> on a destructive command) and without
    /// the hidden options. The Mac tool prints the same JSON.
    /// </summary>
    public JsonObject ToJson()
    {
        var o = Source != null ? (JsonObject)Source.DeepClone() : new JsonObject { ["path"] = new JsonArray(Path.Select(p => (JsonNode?)JsonValue.Create(p)).ToArray()), ["summary"] = Summary, ["tier"] = Tiers.Name(Tier),
            ["platforms"] = new JsonArray(Platforms.Select(p => (JsonNode?)JsonValue.Create(p)).ToArray()) };
        o["area"] ??= Area;
        if (Tier == Tier.Destructive) o["confirm"] = true;
        if (o["options"] is JsonArray options)
        {
            for (var i = options.Count - 1; i >= 0; i--) if (options[i] is JsonObject opt && opt["hidden"]?.GetValue<bool>() == true) options.RemoveAt(i);
            if (options.Count == 0) o.Remove("options");
        }
        return o;
    }
}

/// <summary>The merged table: the core commands, the generated rows of the old syntax, and the area fragments.</summary>
public sealed class CliTable
{
    private readonly List<CliCommand> commands;
    public CliTable(IEnumerable<CliCommand> commands) { this.commands = commands.ToList(); }
    public IReadOnlyList<CliCommand> Commands => commands;

    public CliCommand? Find(IReadOnlyList<string> path) =>
        commands.FirstOrDefault(c => c.Path.SequenceEqual(path, StringComparer.Ordinal)) ?? commands.FirstOrDefault(c => c.Aliases.Any(a => a.SequenceEqual(path, StringComparer.Ordinal)));      // an alias is another path for the same command (macro cancel for macro stop)

    public IEnumerable<CliCommand> Children(IReadOnlyList<string> prefix) =>
        commands.Where(c => c.Path.Count == prefix.Count + 1 && c.Path.Take(prefix.Count).SequenceEqual(prefix, StringComparer.Ordinal));

    /// <summary>An entry that only has subcommands (<c>job</c>, <c>keep-awake</c>).</summary>
    public bool IsGroup(CliCommand c) => c.IsGroup || (c.Request == null && HasChildren(c.Path));

    public bool HasChildren(IReadOnlyList<string> path) => commands.Any(c => c.Path.Count > path.Count && c.Path.Take(path.Count).SequenceEqual(path, StringComparer.Ordinal))
        || commands.Any(c => c.Aliases.Any(a => a.Count > path.Count && a.Take(path.Count).SequenceEqual(path, StringComparer.Ordinal)));

    public IEnumerable<string> TopWords => commands.Select(c => c.Path[0]).Distinct(StringComparer.Ordinal);

    // ---- loading

    private static CliTable? cached;

    /// <summary>The order the fragments merge in (tools/gen_automation_tables.py AREAS): the order the Mac table and so the help, the completion scripts and the goldens list commands in.</summary>
    private static readonly string[] AreaOrder = { "core", "settings", "workspaces", "macros", "devices", "windows", "diagnostics", "extras" };

    /// <summary>
    /// The table the tool runs on: every embedded fragment of docs/schemas/cli (core.json first, then the areas in the order of AreaOrder, then any other by name). A path that two fragments define keeps the
    /// first. Groups are made for any prefix that has no entry of its own.
    /// </summary>
    public static CliTable Default()
    {
        if (cached != null) return cached;
        var asm = typeof(CliTable).Assembly;
        var all = new List<CliCommand>();
        void Add(CliCommand c) { if (all.All(x => !x.Path.SequenceEqual(c.Path, StringComparer.Ordinal))) all.Add(c); }
        foreach (var name in asm.GetManifestResourceNames().Where(n => n.StartsWith("cli/", StringComparison.Ordinal) && n.EndsWith(".json", StringComparison.Ordinal))
                     .OrderBy(n => { var i = Array.IndexOf(AreaOrder, Path.GetFileNameWithoutExtension(n)); return i >= 0 ? i : AreaOrder.Length; }).ThenBy(n => n, StringComparer.Ordinal))
        {
            using var s = asm.GetManifestResourceStream(name)!; using var r = new StreamReader(s);
            foreach (var c in FromJson(r.ReadToEnd())) Add(c);
        }
        foreach (var c in all.ToList())
            for (var n = 1; n < c.Path.Count; n++)
                if (all.All(x => !x.Path.SequenceEqual(c.Path.Take(n), StringComparer.Ordinal)))
                    all.Add(Group(c.Path.Take(n).ToArray(), c.Area));
        for (var i = 0; i < all.Count; i++)
            if (all[i].IsGroup && all[i].Summary.EndsWith(" commands", StringComparison.Ordinal))
            {
                var verbs = all.Where(x => x.Path.Count == all[i].Path.Count + 1 && x.Path.Take(all[i].Path.Count).SequenceEqual(all[i].Path, StringComparer.Ordinal)).Select(x => x.Path[^1]);
                all[i] = all[i] with { Summary = string.Join(", ", verbs) };
            }
        return cached = new CliTable(all);
    }

    private static CliCommand Group(string[] path, string area) => new(path, path[^1] + " commands", null, area, Array.Empty<CliPositional>(), Array.Empty<CliOption>(), null, Tier.Safe, false, false, false,
        new[] { "mac", "windows" }, new CliOutput("message"), false, Array.Empty<IReadOnlyList<string>>(), Array.Empty<CliExample>(), Array.Empty<int>()) { IsGroup = true };

    public static IEnumerable<CliCommand> FromJson(string json)
    {
        var root = JsonNode.Parse(json) as JsonArray ?? new JsonArray();
        foreach (var n in root.OfType<JsonObject>()) yield return One(n);
    }

    private static IReadOnlyList<string> Strings(JsonNode? n) => (n as JsonArray)?.Select(x => x?.GetValue<string>() ?? "").ToArray() ?? Array.Empty<string>();

    private static CliCommand One(JsonObject n)
    {
        var path = Strings(n["path"]);
        var positionals = (n["positionals"] as JsonArray)?.OfType<JsonObject>().Select(p => new CliPositional(
            p["name"]!.GetValue<string>(), p["type"]?.GetValue<string>() ?? "string", p["ref"]?.GetValue<string>(), p["enum"] is JsonArray pe ? Strings(pe) : null,
            p["required"]?.GetValue<bool>() ?? true, p["variadic"]?.GetValue<bool>() ?? false, p["description"]?.GetValue<string>())).ToArray() ?? Array.Empty<CliPositional>();
        var options = (n["options"] as JsonArray)?.OfType<JsonObject>().Select(o => new CliOption(
            o["name"]!.GetValue<string>(), o["type"]?.GetValue<string>() ?? "string", o["short"]?.GetValue<string>(), o["ref"]?.GetValue<string>(), o["enum"] is JsonArray oe ? Strings(oe) : null,
            o["min"]?.GetValue<double>(), o["max"]?.GetValue<double>(), o["default"]?.DeepClone(), o["required"]?.GetValue<bool>() ?? false, o["repeatable"]?.GetValue<bool>() ?? false,
            o["description"]?.GetValue<string>(), o["legacyNames"] is JsonArray ln ? Strings(ln) : null,
            o["hidden"]?.GetValue<bool>() ?? false, o["standsFor"]?.GetValue<string>())).ToArray() ?? Array.Empty<CliOption>();
        CliRequest? request = null;
        if (n["request"] is JsonObject r)
            request = new CliRequest(r["method"]?.GetValue<string>() ?? "GET", r["route"]?.GetValue<string>() ?? "",
                (r["query"] as JsonObject)?.ToDictionary(k => k.Key, k => k.Value!.GetValue<string>()) ?? new Dictionary<string, string>(),
                (r["body"] as JsonObject)?.ToDictionary(k => k.Key, k => k.Value!.GetValue<string>()) ?? new Dictionary<string, string>(),
                r["bodyFromFile"]?.GetValue<string>(), (r["rpc"] as JsonObject)?["command"]?.GetValue<string>());
        var output = n["output"] is JsonObject o2
            ? new CliOutput(o2["kind"]?.GetValue<string>() ?? "message", o2["itemsPath"]?.GetValue<string>(),
                (o2["columns"] as JsonArray)?.OfType<JsonObject>().Select(c => new CliColumn(c["header"]!.GetValue<string>(), c["path"]!.GetValue<string>(), c["width"]?.GetValue<int>())).ToArray(), o2["quietPath"]?.GetValue<string>())
            : new CliOutput("message");
        var tier = Tiers.Parse(n["tier"]?.GetValue<string>()) ?? Tier.Safe;
        return new CliCommand(path, n["summary"]?.GetValue<string>() ?? "", n["description"]?.GetValue<string>(), n["area"]?.GetValue<string>() ?? "core", positionals, options, request, tier,
            n["async"]?.GetValue<bool>() ?? false, n["dryRun"]?.GetValue<bool>() ?? false, (n["confirm"]?.GetValue<bool>() ?? false) || tier == Tier.Destructive,
            n["platforms"] is JsonArray pl ? Strings(pl) : new[] { "mac", "windows" }, output, n["legacyJson"]?.GetValue<bool>() ?? false,
            (n["aliases"] as JsonArray)?.Select(a => Strings(a)).ToArray() ?? Array.Empty<IReadOnlyList<string>>(),
            (n["examples"] as JsonArray)?.OfType<JsonObject>().Select(e => new CliExample(e["command"]!.GetValue<string>(), e["description"]?.GetValue<string>() ?? "")).ToArray() ?? Array.Empty<CliExample>(),
            (n["exitCodes"] as JsonArray)?.Select(e => e!.GetValue<int>()).ToArray() ?? Array.Empty<int>())
        { IsGroup = n["group"]?.GetValue<bool>() ?? false, Legacy = request?.RpcCommand != null, Source = (JsonObject)n.DeepClone() };
    }
}
