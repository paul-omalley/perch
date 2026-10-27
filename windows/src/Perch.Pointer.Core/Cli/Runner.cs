using System.Globalization;
using System.Net.Http;
using System.Text;
using System.Text.Json.Nodes;
using Perch.Pointer.Core.V2;

namespace Perch.Pointer.Core.Cli;

/// <summary>One run of the perch tool: parse, help, connect, send, print, exit code. Everything it needs from the world comes in through <see cref="AutomationCliOptions"/> and the HTTP handler, so it all runs in tests.</summary>
public sealed partial class CliRun
{
    public const string ApiVersion = "2.0";

    private readonly TextWriter output, error;
    private readonly AutomationCliOptions options;
    private readonly HttpClient http;
    private readonly CliTable table;
    private readonly CancellationToken ct;
    private ParsedCommand parsed = null!;
    private GlobalFlags flags => parsed.Flags;
    private CliClient client = null!;

    public CliRun(TextWriter output, TextWriter error, AutomationCliOptions options, HttpMessageHandler? handler, CancellationToken ct, CliTable? table = null)
    {
        this.output = output; this.error = error; this.options = options; this.ct = ct;
        this.table = table ?? CliTable.Default();
        http = handler == null ? new HttpClient() : new HttpClient(handler, disposeHandler: false);
        http.Timeout = Timeout.InfiniteTimeSpan;
    }

    private string ToolVersion => options.ToolVersion ?? typeof(CliRun).Assembly.GetName().Version?.ToString(3) ?? "0.0.0";
    private bool Interactive => options.Interactive?.Invoke() ?? (!Console.IsInputRedirected && !Console.IsErrorRedirected);
    private string? Env(string name) => options.Env != null ? options.Env(name) : Environment.GetEnvironmentVariable(name);

    public async Task<int> RunAsync(IReadOnlyList<string> args)
    {
        try { return await RunCore(args).ConfigureAwait(false); }
        catch (OperationCanceledException) { return CliExit.Ok; }
        finally { http.Dispose(); }
    }

    private async Task<int> RunCore(IReadOnlyList<string> args)
    {
        parsed = Parser.Parse(args, table);
        if (Env("PERCH_LENIENT") == "1") flags.Lenient = true;
        foreach (var w in parsed.Warnings) error.WriteLine("perch: warning: " + w);

        if (parsed.Error is { } pe)
        {
            if (flags.Help && parsed.Command == null) return PrintHelp();
            error.WriteLine("perch: " + pe.Message);
            if (pe.Usage != null) error.WriteLine("usage: " + Help.UsageLine(pe.Usage));
            if (pe.Hint != null) error.WriteLine("hint: " + pe.Hint);
            return CliExit.Usage;
        }

        var cmd = parsed.Command;
        if (flags.Help) return PrintHelp();
        if (flags.Version && (cmd == null || cmd.Path[0] != "version")) { cmd = table.Find(new[] { "version" })!; parsed.Command = cmd; }
        if (cmd == null)
        {
            // Bare perch is the top-level help; a group on its own ("perch job") is a usage mistake that says what is missing.
            if (parsed.Words.Count == 0) return PrintHelp();
            error.WriteLine($"perch: {string.Join(" ", parsed.Words)} needs a command.");
            error.Write(Help.ForGroup(table, parsed.Words));
            return CliExit.Usage;
        }

        // Commands that need no connection.
        switch (cmd.Name)
        {
            case "help": return HelpCommand();
            case "schema": output.WriteLine(Render.Pretty(SchemaDocument())); return CliExit.Ok;
            case "completion": return CompletionCommand();
        }

        AutomationInvocation? invocation = null;
        if (cmd.Legacy && cmd.Request?.RpcCommand != null)
        {
            invocation = LegacyInvocation(cmd);
            if (invocation == null) { error.WriteLine("perch: I did not understand that."); error.WriteLine("usage: " + Help.UsageLine(cmd)); return CliExit.Usage; }
        }

        client = new CliClient(http, options, flags);
        var connected = await client.ConnectAsync(flags.Launch, ct).ConfigureAwait(false);
        if (connected.Link == null)
        {
            if (cmd.Name == "doctor") return await Doctor(connected).ConfigureAwait(false);
            if (cmd.Name == "version") return Version(null);
            return NotRunning(connected);
        }
        var link = connected.Link;
        if (link.Major is { } major && major > 2 && cmd.Name != "doctor" && cmd.Name != "version") { error.WriteLine("perch: this Perch speaks a newer API than this tool.\nhint: Update the perch tool."); return CliExit.Unsupported; }
        if (link.IsOld && !cmd.Legacy && cmd.Name is not ("ping" or "state" or "commands" or "version" or "doctor"))
        {
            error.WriteLine("perch: this Perch is older than the perch tool.\nhint: Update Perch."); return CliExit.Unsupported;
        }

        try
        {
            switch (cmd.Name)
            {
                case "ping": return Ping(link);
                case "version": return Version(link);
                case "doctor": return await Doctor(connected).ConfigureAwait(false);
                case "state": return await State(link).ConfigureAwait(false);
                case "commands": return await Commands(link).ConfigureAwait(false);
                case "capabilities": return await Capabilities().ConfigureAwait(false);
                case "events": return await Events().ConfigureAwait(false);
                case "job wait": return await JobWait().ConfigureAwait(false);
            }
            return cmd.Legacy ? await RunLegacy(cmd, invocation!, link).ConfigureAwait(false) : await RunGeneric(cmd).ConfigureAwait(false);
        }
        catch (Exception e) when (e is HttpRequestException or TaskCanceledException or IOException)
        {
            if (ct.IsCancellationRequested) return CliExit.Ok;
            error.WriteLine("perch: Perch did not answer: " + e.Message);
            return e is TaskCanceledException ? CliExit.Timeout : CliExit.NotRunning;
        }
    }

    /// <summary>Exit 3 with the reason: no file, a file left by a Perch that has quit, or a Perch that does not answer.</summary>
    private int NotRunning(ConnectResult c)
    {
        switch (c.Stage)
        {
            case "process":
                error.WriteLine("perch: Perch is not running: " + c.DiscoveryFile + " is left over from a Perch that has quit.");
                error.WriteLine("hint: Start Perch (or use --launch); it replaces the file.");
                break;
            case "ping":
                error.WriteLine($"perch: Perch did not answer on port {c.Discovery?.Port}. " + (flags.Launch ? "It could not be started." : ""));
                error.WriteLine("hint: Is it still starting? Try again, or run perch doctor.");
                break;
            default:
                error.WriteLine("perch: Perch is not running" + (flags.Launch ? " and could not be started." : "."));
                error.WriteLine("hint: Start Perch (or use --launch).");
                break;
        }
        return CliExit.NotRunning;
    }

    private JsonObject SchemaDocument() => new()
    {
        ["format"] = "perch.cli-schema", ["version"] = 1,
        ["tool"] = new JsonObject { ["version"] = ToolVersion, ["apiVersion"] = ApiVersion },
        ["commands"] = new JsonArray(table.Commands.Select(c => (JsonNode?)c.ToJson()).ToArray()),
    };

    // ---- help, version, ping

    private int PrintHelp()
    {
        var words = parsed.Words;
        if (parsed.Command != null) output.Write(Help.ForCommand(table, parsed.Command));
        else if (words.Count > 0) output.Write(Help.ForGroup(table, words));
        else output.Write(Help.Global(table));
        return CliExit.Ok;
    }

    private int HelpCommand()
    {
        var words = parsed.Positionals.TryGetValue("topic", out var t) ? Parser.ShellSplit(t) : new List<string>();
        if (words.Count == 0) { output.Write(Help.Global(table)); return CliExit.Ok; }
        if (words.Count == 1 && Help.Topic(words[0]) is { } topic) { output.Write(topic); return CliExit.Ok; }
        for (var n = Math.Min(3, words.Count); n >= 1; n--)
        {
            var path = words.Take(n).ToList();
            if (table.Find(path) is { } c) { output.Write(table.IsGroup(c) ? Help.ForGroup(table, path) : Help.ForCommand(table, c)); return CliExit.Ok; }
        }
        error.WriteLine($"perch: no help for \"{string.Join(" ", words)}\".");
        error.WriteLine($"hint: topics are {string.Join(", ", Help.TopicNames)}; or give a command, like perch help job wait.");
        return CliExit.Usage;
    }

    private int Ping(ServerLink link)
    {
        var body = JsonNode.Parse(link.PingBody);
        if (flags.Json || flags.Envelope) { output.WriteLine(Render.Pretty(body)); return CliExit.Ok; }
        output.WriteLine($"Perch is running ({Render.Compact(body)})");
        return CliExit.Ok;
    }

    private int Version(ServerLink? link)
    {
        if (flags.Json || flags.Envelope)
        {
            var o = new JsonObject { ["tool"] = new JsonObject { ["version"] = ToolVersion, ["apiVersion"] = ApiVersion } };
            if (link != null) o["app"] = new JsonObject { ["version"] = link.AppVersion, ["platform"] = link.Platform, ["apiVersion"] = link.ApiVersion };
            output.WriteLine(Render.Pretty(o));
            return CliExit.Ok;
        }
        output.WriteLine($"perch {ToolVersion} (api {ApiVersion}), " + (link == null ? "Perch is not running" : $"Perch {link.AppVersion} on {link.Platform}"));
        return CliExit.Ok;
    }

    /// <summary>The command a row of the old syntax stands for, with its arguments coerced as the old tool did (numbers and on/off become numbers and booleans). Null when it does not make sense.</summary>
    private AutomationInvocation? LegacyInvocation(CliCommand cmd)
    {
        var rpc = cmd.Request!.RpcCommand!;
        var descriptor = CoreModule.BuiltInCommands.FirstOrDefault(d => d.Id == rpc);
        var args = new Dictionary<string, JsonNode?>();
        string? Raw(string name) => parsed.Positionals.TryGetValue(name, out var p) ? p : parsed.Options.TryGetValue(name, out var o) && o != null ? o.GetValue<string>() : null;
        JsonNode Typed(string member, string text) => (descriptor?.Args.FirstOrDefault(a => a.Name == member)?.Type ?? "string") is "number" or "any" ? Automation.Coerce(text) : JsonValue.Create(text)!;

        foreach (var (member, name) in cmd.Request.Body)
            if (Raw(name) is { } text) args[member] = Typed(member, text);
        // an option the row did not map but the command has (workspace run --id)
        foreach (var kv in parsed.Options)
            if (!args.ContainsKey(kv.Key) && descriptor?.Args.Any(a => a.Name == kv.Key) == true && kv.Value != null) args[kv.Key] = Typed(kv.Key, kv.Value.GetValue<string>());
        var required = descriptor?.Args.FirstOrDefault(a => a.Required);
        if (required != null && !args.ContainsKey(required.Name) && rpc is "setting.set" or "setting.get" or "action.run" or "macro.run") return null;
        if (rpc == "setting.set" && !args.ContainsKey("value")) return null;
        return new AutomationInvocation(rpc, args);
    }

    private async Task<int> RunLegacy(CliCommand cmd, AutomationInvocation invocation, ServerLink link)
    {
        var payload = new JsonObject { ["command"] = invocation.Command, ["args"] = new JsonObject(invocation.Args.Select(kv => KeyValuePair.Create(kv.Key, kv.Value?.DeepClone())).ToArray()) }.ToJsonString();
        var v2 = !link.IsOld;
        var r = await client.SendAsync(HttpMethod.Post, v2 ? "/v2/command" : "/v1/command", payload, ct).ConfigureAwait(false);
        // Another v2-only flag turns the old JSON into the envelope (contract section 12.5).
        var oldJson = flags.Json && !flags.Envelope && !flags.Wait && !flags.DryRun;

        if (!v2)
        {
            if (r.Status == 401) { error.WriteLine(TokenRefused); return CliExit.NotAuthorised; }
            var oldExit = r.Status == 200 ? CliExit.Ok : r.Status == 400 ? CliExit.Usage : CliExit.Failed;       // the old tool's own mapping: a 400 was a usage mistake, anything else a failure
            if (flags.Json) { output.WriteLine(Render.Pretty(r.Json)); return oldExit; }
            if (r.Status != 200) { error.WriteLine("perch: " + (r.Json?["error"]?.GetValue<string>() ?? "That did not work.")); return oldExit; }
            return PrintLegacyOk(invocation, r.Json as JsonObject);
        }

        if (r.Json is not JsonObject env) { error.WriteLine("perch: Perch sent something the tool does not understand."); return CliExit.Failed; }
        if (env["ok"]?.GetValue<bool>() == true && env["data"] is JsonObject data)
        {
            if (flags.Envelope) { output.WriteLine(Render.Pretty(env)); return CliExit.Ok; }
            if (oldJson) { output.WriteLine(Render.Pretty(Render.V1Reply(data))); return CliExit.Ok; }
            if (flags.Json) { output.WriteLine(Render.Pretty(data)); return CliExit.Ok; }
            return PrintLegacyOk(invocation, data);
        }
        var err = env["error"] as JsonObject ?? new JsonObject { ["code"] = "internal", ["message"] = "That did not work." };
        var code = err["code"]?.GetValue<string>();
        if (code == "unauthorized") { error.WriteLine(TokenRefused); return CliExit.NotAuthorised; }
        if (flags.Envelope) { output.WriteLine(Render.Pretty(env)); return ErrorsExit(code); }
        if (oldJson) { output.WriteLine(Render.Pretty(Render.V1Error(err))); return ErrorsExit(code); }
        if (flags.Json) { output.WriteLine(Render.Pretty(err)); return ErrorsExit(code); }
        error.Write(Render.ErrorText(err));
        return ErrorsExit(code);
    }

    private const string TokenRefused = "perch: Not authorised: Perch did not accept the token (it may have restarted).\nhint: Try again, or run perch doctor.";

    private static int ErrorsExit(string? code) => ErrorCodes.ExitForName(code);

    private int PrintLegacyOk(AutomationInvocation invocation, JsonObject? data)
    {
        if (flags.Quiet) return CliExit.Ok;
        if (invocation.Command == "setting.get" && data?["value"] is { } value) output.WriteLine(AutomationCli.ValueText(value));
        else output.WriteLine(data?["message"]?.GetValue<string>() ?? "Done.");
        return CliExit.Ok;
    }

    private async Task<int> State(ServerLink link)
    {
        var v2 = !link.IsOld;
        var r = await client.SendAsync(HttpMethod.Get, v2 ? "/v2/state" : "/v1/state", null, ct).ConfigureAwait(false);
        if (r.Status == 401) { error.WriteLine(TokenRefused); return CliExit.NotAuthorised; }
        if (r.Status != 200) return Report(r);
        if (!v2) { output.WriteLine(Render.Pretty(r.Json)); return CliExit.Ok; }
        var data = (r.Json?["data"] as JsonObject) ?? new JsonObject();
        if (flags.Envelope) output.WriteLine(Render.Pretty(r.Json));
        else if (flags.Json) output.WriteLine(Render.Pretty(Render.V1State(data)));
        else output.WriteLine(Render.Pretty(data));
        return CliExit.Ok;
    }

    private async Task<int> Commands(ServerLink link)
    {
        var v2 = !link.IsOld;
        var r = await client.SendAsync(HttpMethod.Get, v2 ? "/v2/commands" : "/v1/commands", null, ct).ConfigureAwait(false);
        if (r.Status == 401) { error.WriteLine(TokenRefused); return CliExit.NotAuthorised; }
        if (r.Status != 200) return Report(r);
        var list = v2 ? (r.Json?["data"]?["items"] as JsonArray) : (r.Json as JsonArray);
        if (flags.Envelope) { output.WriteLine(Render.Pretty(r.Json)); return CliExit.Ok; }
        if (flags.Json)
        {
            // the bare array of API v1: {id, title, safety, args: [names], summary}
            var bare = new JsonArray((list ?? new JsonArray()).OfType<JsonObject>().Select(c => (JsonNode?)new JsonObject
            {
                ["id"] = c["id"]?.DeepClone(), ["title"] = c["title"]?.DeepClone(), ["safety"] = (c["tier"] ?? c["safety"])?.DeepClone(), ["summary"] = c["summary"]?.DeepClone(),
                ["args"] = new JsonArray((c["args"] as JsonArray ?? new JsonArray()).Select(a => (JsonNode?)(a is JsonObject ao ? ao["name"]?.DeepClone() : a?.DeepClone())).ToArray()),
            }).ToArray());
            output.WriteLine(Render.Pretty(bare));
            return CliExit.Ok;
        }
        foreach (var c in list ?? new JsonArray())
        {
            var tier = Render.Value(c?["tier"] ?? c?["safety"]);
            output.WriteLine($"{Render.Value(c?["id"]),-22} {(tier == "guarded" ? "[guarded] " : "")}{Render.Value(c?["summary"])}");
        }
        return CliExit.Ok;
    }

    private async Task<int> Capabilities()
    {
        var r = await client.SendAsync(HttpMethod.Get, "/v2/capabilities", null, ct).ConfigureAwait(false);
        if (!IsOk(r, out var env)) return Report(r);
        if (flags.Envelope) output.WriteLine(Render.Pretty(env));
        else if (flags.Json) output.WriteLine(Render.Pretty(env!["data"]));
        else output.Write(Render.Capabilities((JsonObject)env!["data"]!));
        return CliExit.Ok;
    }

    // ---- errors and replies

    private static bool IsOk(HttpResult r, out JsonObject? env)
    {
        env = r.Json as JsonObject;
        return r.Status is >= 200 and < 300 && env?["ok"]?.GetValue<bool>() == true && env["data"] is JsonObject;
    }

    /// <summary>Print an error reply the way the flags ask, and return its exit code.</summary>
    private int Report(HttpResult r)
    {
        var env = r.Json as JsonObject;
        var err = env?["error"] as JsonObject;
        if (err == null)
        {
            var text = (r.Json as JsonObject)?["error"]?.GetValue<string>() ?? "That did not work.";
            if (r.Status == 401) { error.WriteLine(TokenRefused); return CliExit.NotAuthorised; }
            error.WriteLine("perch: " + text);
            return CliExit.Failed;
        }
        var code = err["code"]?.GetValue<string>();
        if (code == "unauthorized") { error.WriteLine(TokenRefused); return CliExit.NotAuthorised; }
        if (flags.Envelope) output.WriteLine(Render.Pretty(env));
        else if (flags.Json) output.WriteLine(Render.Pretty(err));
        else error.Write(Render.ErrorText(err));
        return ErrorsExit(code);
    }
}

/// <summary>The exit codes of contract section 3.4.</summary>
public static class CliExit
{
    public const int Ok = 0, Failed = 1, Usage = 2, NotRunning = 3, NotAuthorised = 4, Validation = 5, Denied = 6, Unsupported = 7, NotFound = 8, Timeout = 9, Conflict = 10, Cancelled = 11, Ambiguous = 12, NeedsConfirmation = 13;
}
