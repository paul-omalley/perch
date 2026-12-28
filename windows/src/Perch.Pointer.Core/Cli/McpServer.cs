using System.Text.Json;
using System.Text.Json.Nodes;
using Perch.Pointer.Core.V2;

namespace Perch.Pointer.Core.Cli;

/// <summary>Perch's answer to one request the MCP server made.</summary>
public sealed record McpReply(bool Ok, JsonNode? Body);

/// <summary>Ask a running Perch: method, path (with query) and body.</summary>
public delegate Task<McpReply> McpCall(string method, string path, string? body, CancellationToken ct);

/// <summary>
/// <c>perch mcp</c>: a Model Context Protocol server on standard input and output (one JSON-RPC message a line), so an assistant on this computer can
/// use Perch. It has one tool for every automation command and three that reach the other /v2 routes by method, so that a client can ask for, or refuse,
/// each on its own. It adds no rights: every call goes to Perch with the token, and Perch applies its tiers (a destructive call still needs confirm).
/// </summary>
public sealed class McpServer
{
    public const string ProtocolVersion = "2025-06-18";
    private static readonly string[] KnownVersions = { "2024-11-05", "2025-03-26", ProtocolVersion, "2025-11-25" };
    private static readonly string[] ReadOnlyCommands = { "audio.list", "desk-kvm.read", "setting.get" };

    private sealed record Tool(string Name, string Description, JsonObject Schema, bool ReadOnly, bool Destructive, string? Command);

    private readonly McpCall call;
    private readonly CliTable table;
    private readonly string version;
    private readonly IReadOnlyList<Tool> tools;

    public McpServer(McpCall call, CliTable table, string version, IEnumerable<string>? deny = null, bool readOnly = false)
    {
        this.call = call;
        this.table = table;
        this.version = version;
        var denied = (deny ?? Array.Empty<string>()).Select(d => d.Trim()).Where(d => d.Length > 0).ToList();
        bool Matches(string pattern, string? name) => name != null &&
            (pattern.EndsWith('*') ? name.StartsWith(pattern[..^1], StringComparison.OrdinalIgnoreCase) : name.Equals(pattern, StringComparison.OrdinalIgnoreCase));
        var all = AllTools().ToList();
        bool Hits(string pattern, Tool t) => Matches(pattern, t.Name) || Matches(pattern, t.Command);
        UnknownDenials = denied.Where(p => !all.Any(t => Hits(p, t))).ToList();
        tools = all.Where(t => (!readOnly || t.ReadOnly) && !denied.Any(p => Hits(p, t))).ToList();
    }

    /// <summary>Entries of --deny that match no tool or command: a mistake, since what was meant to be left out is still there.</summary>
    public IReadOnlyList<string> UnknownDenials { get; }

    public static string ToolName(string command) => command.Replace('.', '_');

    // ---- the tools

    private static JsonObject Schema(IEnumerable<(string Name, JsonObject Property, bool Required)> properties)
    {
        var list = properties.ToList();
        var o = new JsonObject
        {
            ["type"] = "object",
            ["properties"] = new JsonObject(list.Select(p => KeyValuePair.Create(p.Name, (JsonNode?)p.Property.DeepClone()))),
        };
        var required = list.Where(p => p.Required).Select(p => (JsonNode?)JsonValue.Create(p.Name)).ToArray();
        if (required.Length > 0) o["required"] = new JsonArray(required);
        return o;
    }

    private static JsonObject Property(string? type, string description)
    {
        var o = new JsonObject { ["description"] = description };
        if (type != null) o["type"] = type;
        return o;
    }

    private static IEnumerable<Tool> AllTools()
    {
        foreach (var d in CoreModule.BuiltInCommands)
        {
            var args = d.Args.Select(a =>
            {
                var p = Property(a.Type == "any" ? null : a.Type, a.Description ?? a.Name);
                if (a.Enum != null) p["enum"] = new JsonArray(a.Enum.Select(e => (JsonNode?)JsonValue.Create(e)).ToArray());
                if (a.Min != null) p["minimum"] = a.Min;
                if (a.Max != null) p["maximum"] = a.Max;
                return (a.Name, p, a.Required);
            });
            yield return new Tool(ToolName(d.Id), $"{d.Summary} ({Tiers.Name(d.Tier)})", Schema(args), ReadOnlyCommands.Contains(d.Id), d.Tier != Tier.Safe, d.Id);
        }

        yield return new Tool("perch_state", "What Perch is doing now: which features are on, the active scene, the workspace and macros running.",
            Schema(Array.Empty<(string, JsonObject, bool)>()), true, false, null);
        yield return new Tool("perch_routes", "List the /v2 routes (devices, bindings, settings, workspaces, macros, windows, backups and more) for the perch_api tools. Give a word to narrow the list.",
            Schema(new[] { ("search", Property("string", "A word to look for, such as workspace or binding"), false) }), true, false, null);

        var path = ("path", Property("string", "A /v2 path, with any query, such as /v2/workspaces?limit=20"), true);
        var body = ("body", Property("object", "The request body"), false);
        var confirm = ("confirm", Property("boolean", "Set only when the person has agreed to what would be deleted or replaced. Without it Perch says what would happen."), false);
        yield return new Tool("perch_api_read", "Read anything from Perch's API (GET).", Schema(new[] { path }), true, false, null);
        yield return new Tool("perch_api_change", "Create or change something through Perch's API (POST, PUT or PATCH). Commands have tools of their own.",
            Schema(new[] { ("method", new JsonObject { ["type"] = "string", ["enum"] = new JsonArray("POST", "PUT", "PATCH") }, true), path, body, confirm }), false, true, null);
        yield return new Tool("perch_api_delete", "Delete something through Perch's API (DELETE).", Schema(new[] { path, confirm }), false, true, null);
    }

    // ---- the protocol

    /// <summary>Answer messages until the input ends.</summary>
    public async Task RunAsync(TextReader input, TextWriter output, CancellationToken ct)
    {
        while (!ct.IsCancellationRequested && await input.ReadLineAsync(ct).ConfigureAwait(false) is { } line)
        {
            if (line.Trim().Length == 0) continue;
            var reply = await HandleAsync(line, ct).ConfigureAwait(false);
            if (reply == null) continue;
            await output.WriteAsync(reply.ToJsonString() + "\n").ConfigureAwait(false);
            await output.FlushAsync(ct).ConfigureAwait(false);
        }
    }

    /// <summary>The reply to one message, or null when it wants none (a notification).</summary>
    public async Task<JsonObject?> HandleAsync(string line, CancellationToken ct = default)
    {
        JsonObject? message;
        try { message = JsonNode.Parse(line) as JsonObject; }
        catch (JsonException) { return Error(null, -32700, "That is not JSON."); }
        if (message == null) return Error(null, -32600, "That is not a request.");
        var id = message["id"];
        var method = message["method"] is JsonValue m && m.TryGetValue<string>(out var name) ? name : null;
        if (id == null) return null;
        if (method == null) return message.ContainsKey("result") || message.ContainsKey("error") ? null : Error(id, -32600, "That is not a request.");
        var parameters = message["params"] as JsonObject ?? new JsonObject();
        switch (method)
        {
            case "initialize":
                var asked = parameters["protocolVersion"] is JsonValue v && v.TryGetValue<string>(out var s) ? s : null;
                return Result(id, new JsonObject
                {
                    ["protocolVersion"] = asked != null && KnownVersions.Contains(asked) ? asked : ProtocolVersion,
                    ["capabilities"] = new JsonObject { ["tools"] = new JsonObject() },
                    ["serverInfo"] = new JsonObject { ["name"] = "perch", ["version"] = version },
                });
            case "ping": return Result(id, new JsonObject());
            case "tools/list":
                return Result(id, new JsonObject
                {
                    ["tools"] = new JsonArray(tools.Select(t => (JsonNode?)new JsonObject
                    {
                        ["name"] = t.Name, ["description"] = t.Description, ["inputSchema"] = t.Schema.DeepClone(),
                        ["annotations"] = new JsonObject { ["readOnlyHint"] = t.ReadOnly, ["destructiveHint"] = t.Destructive, ["openWorldHint"] = false },
                    }).ToArray()),
                });
            case "tools/call":
                var wanted = parameters["name"] is JsonValue n && n.TryGetValue<string>(out var called) ? called : "";
                var tool = tools.FirstOrDefault(t => t.Name == wanted);
                if (tool == null) return Error(id, -32602, $"There is no tool \"{wanted}\" (it may have been denied).");
                var (ok, text) = await CallAsync(tool, parameters["arguments"] as JsonObject ?? new JsonObject(), ct).ConfigureAwait(false);
                return Result(id, new JsonObject
                {
                    ["content"] = new JsonArray(new JsonObject { ["type"] = "text", ["text"] = text }),
                    ["isError"] = !ok,
                });
            default: return Error(id, -32601, $"Perch has no method \"{method}\".");
        }
    }

    private static JsonObject Result(JsonNode id, JsonObject result) => new() { ["jsonrpc"] = "2.0", ["id"] = id.DeepClone(), ["result"] = result };

    private static JsonObject Error(JsonNode? id, int code, string text) =>
        new() { ["jsonrpc"] = "2.0", ["id"] = id?.DeepClone(), ["error"] = new JsonObject { ["code"] = code, ["message"] = text } };

    // ---- the calls

    private static string? Text(JsonObject args, string name) => args[name] is JsonValue v && v.TryGetValue<string>(out var s) ? s : null;

    private async Task<(bool Ok, string Text)> CallAsync(Tool tool, JsonObject args, CancellationToken ct)
    {
        if (tool.Command != null)
        {
            var reply = await call("POST", "/v2/command", new JsonObject { ["command"] = tool.Command, ["args"] = args.DeepClone() }.ToJsonString(), ct).ConfigureAwait(false);
            // The whole state comes back with every command; perch_state gives it when it is wanted.
            // What desk-kvm.read read is only in that state, so its monitors are kept.
            if (reply.Ok && reply.Body is JsonObject data)
            {
                if (tool.Command == "desk-kvm.read" && (data["state"] as JsonObject)?["deskKvm"] is { } monitors) data["deskKvm"] = monitors.DeepClone();
                data.Remove("state");
            }
            return Say(reply);
        }
        if (tool.Name == "perch_state") return Say(await call("GET", "/v2/state", null, ct).ConfigureAwait(false));
        if (tool.Name == "perch_routes") return (true, Routes(Text(args, "search")));

        var method = tool.Name switch { "perch_api_read" => "GET", "perch_api_delete" => "DELETE", _ => Text(args, "method")?.ToUpperInvariant() ?? "" };
        if (tool.Name == "perch_api_change" && method is not ("POST" or "PUT" or "PATCH")) return (false, "method is POST, PUT or PATCH.");
        var path = Text(args, "path") ?? "";
        if (Refusal(method, path) is { } why) return (false, why);

        // Only the confirm argument confirms: one written into the path or the body does not count.
        var confirmed = args["confirm"] is JsonValue c && c.TryGetValue<bool>(out var yes) && yes;
        var parts = path.Split('?', 2);
        var query = parts.Length > 1 ? parts[1].Split('&').Where(q => !Uri.UnescapeDataString(q.Split('=')[0]).Equals("confirm", StringComparison.OrdinalIgnoreCase)).ToList() : new List<string>();
        if (confirmed && method == "DELETE") query.Add("confirm=true");
        var target = query.Count > 0 ? parts[0] + "?" + string.Join("&", query) : parts[0];

        string? body = null;
        if (method is "POST" or "PUT" or "PATCH")
        {
            var o = args["body"] is JsonObject given ? (JsonObject)given.DeepClone() : new JsonObject();
            o.Remove("confirm");
            if (confirmed) o["confirm"] = true;
            body = o.ToJsonString();
        }
        return Say(await call(method, target, body, ct).ConfigureAwait(false));
    }

    private static (bool, string) Say(McpReply reply) => (reply.Ok, reply.Body?.ToJsonString() ?? (reply.Ok ? "Done." : "Perch did not answer."));

    /// <summary>Why a path may not be called, or null. Commands are refused here so that denying a command's tool cannot be got round.</summary>
    public static string? Refusal(string method, string path)
    {
        var raw = path.Split('?', 2)[0];
        var route = Uri.UnescapeDataString(raw);
        // Refuse whatever could be tidied into another path before it is matched: spaces, "." and ".." parts.
        if (path.Any(char.IsWhiteSpace) || route.Split('/').Any(part => part is "." or ".." || part != part.Trim()) ||
            !route.StartsWith("/v2/", StringComparison.Ordinal) || route.Contains("..") || route.Contains("//") || route.Contains('\\') || route.Contains('#') || route.Any(char.IsControl))
            return "path is a /v2 path, such as /v2/workspaces.";
        route = route.TrimEnd('/');
        if (route.Equals("/v2/events", StringComparison.OrdinalIgnoreCase)) return "The event stream cannot be read this way; use perch_state.";
        if (method != "GET" && route.Equals("/v2/command", StringComparison.OrdinalIgnoreCase)) return "Commands have tools of their own.";
        return null;
    }

    private string Routes(string? search)
    {
        var rows = table.Commands
            .Where(c => c.Request is { } r && r.RpcCommand == null && r.Route.StartsWith("/v2/", StringComparison.Ordinal))
            .Select(c =>
            {
                var r = c.Request!;
                var extra = string.Join("", r.Query.Count > 0 ? $" query: {string.Join(", ", r.Query.Keys)}." : "", r.Body.Count > 0 ? $" body: {string.Join(", ", r.Body.Keys)}." : "");
                return $"{r.Method} {r.Route} - {c.Summary} ({Tiers.Name(c.Tier)}).{extra}";
            })
            .Distinct()
            .Where(line => string.IsNullOrWhiteSpace(search) || line.Contains(search.Trim(), StringComparison.OrdinalIgnoreCase))
            .ToList();
        return rows.Count == 0 ? "No route matches." : string.Join("\n", rows);
    }
}
