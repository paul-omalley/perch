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
    /// <summary>What <c>doctor --fix</c> did, one sentence each.</summary>
    private readonly List<string> fixedSteps = new();

    /// <summary>Remove a file; true when it is gone afterwards (also when it was never there).</summary>
    private static bool RemoveFileForReal(string path)
    {
        try { File.Delete(path); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        return !File.Exists(path);
    }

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
        if (parsed.Error == null) foreach (var w in parsed.Warnings) error.WriteLine("perch: warning: " + w);

        if (parsed.Error is { } pe)
        {
            if (flags.Help && parsed.Command == null && pe.Usage != null) return PrintHelp();       // perch job nope --help: the help of the group
            error.WriteLine("perch: " + pe.Message);
            if (pe.Usage != null)
            {
                error.WriteLine("usage: " + (table.IsGroup(pe.Usage) ? $"perch {pe.Usage.Name} <command> [options]" : Help.UsageLine(pe.Usage)));
                error.WriteLine($"Run \"perch {pe.Usage.Name} --help\" for details.");
            }
            else if (pe.TopLevel) error.WriteLine("Run \"perch --help\" for the commands.");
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
            return CliExit.Usage;
        }

        // Commands that need no connection.
        switch (cmd.Name)
        {
            case "help": return HelpCommand();
            case "schema": output.WriteLine(Render.Pretty(SchemaDocument())); return CliExit.Ok;
            case "completion": return CompletionCommand();
            case "mcp": return await Mcp().ConfigureAwait(false);          // connects for each call, so it can start before Perch does
        }

        AutomationInvocation? invocation = null;
        if (cmd.Legacy && cmd.Request?.RpcCommand != null)
        {
            invocation = LegacyInvocation(cmd);
            if (invocation == null) { error.WriteLine("perch: I did not understand that."); error.WriteLine("usage: " + Help.UsageLine(cmd)); return CliExit.Usage; }
        }

        client = new CliClient(http, options, flags);
        var connected = await client.ConnectAsync(flags.Launch, ct).ConfigureAwait(false);
        if (cmd.Name == "doctor" && parsed.Options.TryGetValue("fix", out var fixFlag) && fixFlag?.GetValue<bool>() == true && connected.Stage == "process" && connected.DiscoveryFile is { } stale)
        {
            // --fix: the one safe, reversible fix. An automation.json whose Perch has gone is removed (Perch writes it again when it starts), with the token file beside it.
            var remove = options.RemoveFile ?? RemoveFileForReal;
            var token = System.IO.Path.Combine(System.IO.Path.GetDirectoryName(stale) ?? "", AutomationFiles.TokenName);
            if (remove(stale)) fixedSteps.Add($"Removed {stale}, left over from a Perch that has quit.");
            if (remove(token)) fixedSteps.Add($"Removed {token}.");
            connected = await client.ConnectAsync(flags.Launch, ct).ConfigureAwait(false);
        }
        if (connected.Link == null)
        {
            if (cmd.Name == "doctor") return await Doctor(connected).ConfigureAwait(false);
            if (cmd.Name == "version") return Version(null);
            return NotRunning(connected);
        }
        var link = connected.Link;
        if (link.Major is { } major && major > 2 && cmd.Name != "doctor" && cmd.Name != "version") return Fail($"This Perch speaks a newer API ({link.ApiVersion}) than this tool.", CliExit.Unsupported, "Update the perch tool.");
        if (link.IsOld && !cmd.Legacy && cmd.Name is not ("ping" or "state" or "commands" or "version" or "doctor"))
        {
            return Fail("This Perch is older than the perch tool.", CliExit.Unsupported, "Update Perch.");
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
            return e is TaskCanceledException ? Fail("Perch did not answer in time.", CliExit.Timeout) : Fail("Perch did not answer.", CliExit.NotRunning);
        }
    }

    private static readonly string[] CodeForExit = { "ok", "internal", "invalid-argument", "not-running", "unauthorized", "validation-failed", "permission-denied", "unsupported-on-platform", "not-found", "timeout", "conflict", "cancelled", "ambiguous", "needs-confirmation" };

    /// <summary>
    /// A failure the tool itself found (nothing to ask Perch about): <c>perch: message</c> and <c>hint: ...</c> on stderr, or with --json the error object (with --envelope the whole envelope)
    /// on stdout, as the contract says for every error. The Mac tool does the same.
    /// </summary>
    private int Fail(string message, int exit, string? hint = null)
    {
        if (flags.Json || flags.Envelope)
        {
            var err = new JsonObject { ["code"] = CodeForExit[Math.Clamp(exit, 0, 13)], ["message"] = message };
            if (hint != null) err["hint"] = hint;
            output.WriteLine(Render.Pretty(flags.Envelope
                ? new JsonObject { ["ok"] = false, ["error"] = err, ["meta"] = new JsonObject { ["apiVersion"] = ApiVersion, ["platform"] = "-", ["requestId"] = "-" } }
                : err));
        }
        else { error.WriteLine("perch: " + message); if (hint != null) error.WriteLine("hint: " + hint); }
        return exit;
    }

    /// <summary>Exit 3 with the reason: no file, a file left by a Perch that has quit, or a Perch that does not answer (the Mac tool says the same).</summary>
    private int NotRunning(ConnectResult c)
    {
        switch (c.Stage)
        {
            case "process":
                return Fail("Perch is not running: " + c.DiscoveryFile + " is left over from a Perch that has quit.", CliExit.NotRunning, "Start Perch (or use --launch); it replaces the file.");
            case "ping":
                return Fail($"Perch did not answer on port {flags.Port ?? c.Discovery?.Port}." + (flags.Launch ? " It could not be started." : ""), CliExit.NotRunning, "Is it still starting? Try again, or run perch doctor.");
            default:
                return Fail(flags.Launch ? "Perch is not running and could not be started." : "Perch is not running (or automation is switched off in Settings).", CliExit.NotRunning,
                    "Start Perch (or use --launch), and check Settings, Automation, Allow automation.");
        }
    }

    private async Task<int> Mcp()
    {
        var denied = parsed.Options.TryGetValue("deny", out var d) && d?.GetValue<string>() is { } list ? list.Split(',') : Array.Empty<string>();
        var readOnly = parsed.Options.TryGetValue("read-only", out var r) && r?.GetValue<bool>() == true;
        var server = new McpServer(McpSend, table, options.ToolVersion ?? typeof(McpServer).Assembly.GetName().Version?.ToString(3) ?? ApiVersion, denied, readOnly);
        if (flags.DryRun) { error.WriteLine("perch: mcp has no --dry-run; use --read-only."); return CliExit.Usage; }
        if (server.UnknownDenials.Count > 0) { error.WriteLine($"perch: --deny names no tool or command: {string.Join(", ", server.UnknownDenials)} (separate entries with commas)."); return CliExit.Usage; }
        await server.RunAsync(options.Input ?? Console.In, output, ct).ConfigureAwait(false);
        return CliExit.Ok;
    }

    private async Task<McpReply> McpSend(string method, string path, string? body, CancellationToken token)
    {
        static McpReply No(string code, string message) => new(false, new JsonObject { ["code"] = code, ["message"] = message });
        try
        {
            client = new CliClient(http, options, flags);
            var connected = await client.ConnectAsync(flags.Launch, token).ConfigureAwait(false);
            if (connected.Link == null) return No("not-running", "Perch is not running, or automation is switched off in its Settings.");
            if (connected.Link.IsOld) return No("unsupported-on-platform", "This Perch is older than the perch tool: update Perch.");
            var reply = await client.SendAsync(new HttpMethod(method), path, body, token, flags.Timeout ?? TimeSpan.FromSeconds(120)).ConfigureAwait(false);
            if (reply.Json is not JsonObject env) return No("internal", $"Perch sent a reply this tool cannot read (status {reply.Status}).");
            var ok = env["ok"]?.GetValue<bool>() == true;
            return new McpReply(ok, env[ok ? "data" : "error"]?.DeepClone());
        }
        catch (Exception e) when (e is HttpRequestException or TaskCanceledException or IOException && !token.IsCancellationRequested)
        {
            return e is TaskCanceledException ? No("timeout", "Perch did not answer in time; the change may still be happening.") : No("not-running", "Perch did not answer.");
        }
    }

    private JsonObject SchemaDocument() => new()
    {
        ["format"] = "perch.cli-schema", ["apiVersion"] = ApiVersion,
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
        if (table.Find(words) is { } c) { output.Write(table.IsGroup(c) ? Help.ForGroup(table, words) : Help.ForCommand(table, c)); return CliExit.Ok; }
        error.WriteLine($"perch: no help for \"{string.Join(" ", words)}\".");
        error.WriteLine($"Topics: {string.Join(", ", Help.TopicNames)}. Or a command, for example: perch help job wait");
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
            if (r.Status == 401) return TokenRefused();
            var oldExit = r.Status == 200 ? CliExit.Ok : r.Status == 400 ? CliExit.Usage : CliExit.Failed;       // the old tool's own mapping: a 400 was a usage mistake, anything else a failure
            if (flags.Json) { output.WriteLine(Render.Pretty(r.Json)); return oldExit; }
            if (r.Status != 200) { error.WriteLine("perch: " + (r.Json?["error"]?.GetValue<string>() ?? "That did not work.")); return oldExit; }
            return PrintLegacyOk(invocation, r.Json as JsonObject);
        }

        if (r.Json is not JsonObject env) return Fail($"Perch sent a reply this tool cannot read (status {r.Status}).", CliExit.Failed);
        if (env["ok"]?.GetValue<bool>() == true && env["data"] is JsonObject data)
        {
            if (flags.Envelope) { output.WriteLine(Render.Pretty(env)); return CliExit.Ok; }
            if (oldJson) { output.WriteLine(Render.Pretty(Render.V1Reply(data))); return CliExit.Ok; }
            if (flags.Json) { output.WriteLine(Render.Pretty(data)); return CliExit.Ok; }
            return PrintLegacyOk(invocation, data);
        }
        var err = env["error"] as JsonObject ?? new JsonObject { ["code"] = "internal", ["message"] = "That did not work." };
        var code = err["code"]?.GetValue<string>();
        if (code == "unauthorized") return TokenRefused();
        if (flags.Envelope) { output.WriteLine(Render.Pretty(env)); return ErrorsExit(code); }
        if (oldJson) { output.WriteLine(Render.Pretty(Render.V1Error(err))); return ErrorsExit(code); }
        if (flags.Json) { output.WriteLine(Render.Pretty(err)); return ErrorsExit(code); }
        error.Write(Render.ErrorText(err));
        return ErrorsExit(code);
    }

    private int TokenRefused() => Fail("Not authorised: Perch refused the token.", CliExit.NotAuthorised, "Run perch doctor.");

    private static int ErrorsExit(string? code) => ErrorCodes.ExitForName(code);

    private int PrintLegacyOk(AutomationInvocation invocation, JsonObject? data)
    {
        if (flags.Quiet && invocation.Command != "setting.get") return CliExit.Ok;          // a read still prints its value
        if (invocation.Command == "setting.get" && data?["value"] is { } value) output.WriteLine(AutomationCli.ValueText(value));
        else output.WriteLine(data?["message"]?.GetValue<string>() ?? "Done.");
        return CliExit.Ok;
    }

    private async Task<int> State(ServerLink link)
    {
        var v2 = !link.IsOld;
        var r = await client.SendAsync(HttpMethod.Get, v2 ? "/v2/state" : "/v1/state", null, ct).ConfigureAwait(false);
        if (r.Status == 401) return TokenRefused();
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
        if (r.Status == 401) return TokenRefused();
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
            if (flags.Quiet) { output.WriteLine(Render.Value(c?["id"])); continue; }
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
            if (r.Status == 401) return TokenRefused();
            error.WriteLine("perch: " + text);
            return CliExit.Failed;
        }
        var code = err["code"]?.GetValue<string>();
        if (code == "unauthorized") return TokenRefused();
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
