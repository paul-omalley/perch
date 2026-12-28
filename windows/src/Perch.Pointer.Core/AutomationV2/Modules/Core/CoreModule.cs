using System.Reflection;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace Perch.Pointer.Core.V2;

/// <summary>
/// The core area: state, version, capabilities, the typed RPC commands (<c>/v2/commands</c>, <c>POST /v2/command</c>), the schemas, jobs and events.
/// Everything the other areas stand on. (Ping and the frozen /v1 routes are answered by the router itself.)
/// </summary>
public sealed class CoreModule : IAutomationModule
{
    public string Id => "core";

    public void Register(ModuleBuilder b)
    {
        b.Area(() => new Capability(true));
        foreach (var t in new[] { "stream.hello", "stream.lost", "job.updated", "feature.changed", "setting.changed" }) b.EventType(t);
        b.Feature("events.displayChanged", () => new Capability(false, "The display-change observer is not built on Windows yet."));
        b.Feature("jobs", () => new Capability(true));
        b.Feature("events", () => new Capability(true));
        b.Feature("idempotency", () => new Capability(true));
        b.Feature("ifMatch", () => new Capability(true));

        b.Get("/v2/state", State, "The state of Perch: features, settings, jobs");
        b.Get("/v2/capabilities", Capabilities, "What exists on this platform and build");
        b.Get("/v2/commands", Commands, "The RPC commands, with typed arguments", query: new[] { "limit", "cursor" });
        b.Post("/v2/command", Tier.Safe, RunCommand, "Run an RPC command", body: new[] { "command", "args" });
        b.Get("/v2/schema", SchemaList, "The schemas that can be fetched");
        b.Get("/v2/schema/{name}", Schema, "A JSON Schema from the contract");
        b.Get("/v2/events", Events, "Server-Sent Events", query: new[] { "since", "types", "heartbeat" }, longRunning: true);
        b.Get("/v2/jobs", Jobs, "Jobs, newest first", query: new[] { "state", "kind" });
        b.Get("/v2/jobs/{id}", Job, "One job");
        b.Get("/v2/jobs/{id}/wait", Wait, "Wait for a job", query: new[] { "timeout", "since" }, longRunning: true);
        b.Post("/v2/jobs/{id}/cancel", Tier.Safe, Cancel, "Ask a job to stop", body: Array.Empty<string>());

        // The schemas that ship with the contract (docs/schemas/*.schema.json, embedded in this assembly).
        var asm = typeof(CoreModule).Assembly;
        foreach (var resource in asm.GetManifestResourceNames().Where(n => n.StartsWith("schemas/", StringComparison.Ordinal) && n.EndsWith(".schema.json", StringComparison.Ordinal)))
        {
            var name = resource["schemas/".Length..^".schema.json".Length];
            b.Schema(name, () => { using var s = asm.GetManifestResourceStream(resource)!; using var r = new StreamReader(s); return r.ReadToEnd(); });
        }
    }

    // ---- state, version, capabilities

    private static async Task<RouteResult> State(RouteContext ctx)
    {
        var state = (await ctx.Host.SnapshotAsync().ConfigureAwait(false)).ToJson();
        state["apiVersion"] = V2Options.ApiVersion;
        state["revision"] = ctx.Revision.Current;
        var active = ctx.Jobs.ActiveOfKind("workspace.run");
        var ws = new JsonObject { ["running"] = active != null };
        if (active != null)
        {
            if (active["target"]?["name"] is { } n) ws["name"] = n.DeepClone();
            if (active["progress"] is JsonObject p) { ws["step"] = p["step"]?.DeepClone(); ws["of"] = p["of"]?.DeepClone(); }
        }
        state["workspace"] = ws;
        state["macros"] = new JsonObject { ["running"] = new JsonArray() };
        state["breakTimer"] = new JsonObject { ["on"] = false };
        state["jobs"] = new JsonObject { ["active"] = ctx.Jobs.ActiveCount };
        ctx.Host.Service<IStateExtension>()?.Extend(state);
        return RouteResult.Ok(state);
    }

    private static Task<RouteResult> Capabilities(RouteContext ctx)
    {
        var cat = ctx.S.Catalog;
        var areas = new JsonObject();
        foreach (var id in cat.ModuleIds) areas[id] = (cat.Areas.TryGetValue(id, out var a) ? a() : new Capability(true)).ToJson();
        var features = new JsonObject();
        foreach (var kv in cat.Features.OrderBy(k => k.Key, StringComparer.Ordinal)) features[kv.Key] = kv.Value().ToJson();
        var permissions = new JsonObject();
        var facts = ctx.Host.Facts();
        if (facts.Permissions != null) foreach (var kv in facts.Permissions) permissions[kv.Key] = kv.Value;
        foreach (var kv in cat.Permissions) permissions[kv.Key] = kv.Value(ctx.Host);
        var build = new JsonObject { ["app"] = "Perch", ["version"] = ctx.Host.AppVersion, ["platform"] = ctx.Host.Platform };
        if (facts.Os != null) build["os"] = facts.Os;
        return RouteResult.Ok(new JsonObject
        {
            ["apiVersion"] = V2Options.ApiVersion, ["apis"] = new JsonArray("v1", "v2"), ["build"] = build,
            ["areas"] = areas, ["features"] = features, ["permissions"] = permissions,
            ["limits"] = new JsonObject
            {
                ["bodyBytes"] = V2Options.DefaultMaxBody, ["jobsRetained"] = ctx.Jobs.Retained,
                ["eventsRetained"] = ctx.Events.Capacity, ["maxSseClients"] = EventBus.MaxStreams, ["maxConnections"] = 32,
                ["handlerTimeoutMs"] = (int)ctx.S.Router!.Options.HandlerTimeout.TotalMilliseconds,
            },
        });
    }

    // ---- RPC commands

    public static IReadOnlyList<CommandDescriptor> BuiltInCommands { get; } = Automation.Commands.Select(Describe).ToList();

    private static CommandDescriptor Describe(AutomationCommandInfo info)
    {
        var args = info.Args.Select(a => Arg(info.Id, a)).ToList();
        return new CommandDescriptor(info.Id, info.Title, Tiers.FromSafety(info.Safety), args, info.Summary);
    }

    private static CommandArg Arg(string command, string name) => (command, name) switch
    {
        ("keep-awake.on", "minutes") => new CommandArg("minutes", "number", false, null, 1, 10080, null, "How long, in minutes"),
        ("keep-awake.on", "until") => new CommandArg("until", "string", false, null, null, null, null, "A time, such as 5pm or 17:30"),
        ("keep-awake.on", "app") => new CommandArg("app", "string", false, null, null, null, null, "Stay awake while this app is open"),
        ("break.start", "minutes") => new CommandArg("minutes", "number", false, null, ZoomToolsSettings.MinBreakMinutes, ZoomToolsSettings.MaxBreakMinutes, null, "How long the break is"),
        ("setting.get", "key") => new CommandArg("key", "string", true, Automation.Settings.Select(s => s.Key).ToList(), null, null, null, "A setting key"),
        ("setting.set", "key") => new CommandArg("key", "string", true, Automation.Settings.Select(s => s.Key).ToList(), null, null, null, "A setting key"),
        ("setting.set", "value") => new CommandArg("value", "any", true, null, null, null, null, "The new value"),
        ("action.run", "id") => new CommandArg("id", "string", true, null, null, null, null, "An action id from the catalogue"),
        ("macro.run", "id") => new CommandArg("id", "string", true, null, null, null, null, "A macro id or name"),
        ("workspace.run", "id") => new CommandArg("id", "string", false, null, null, null, null, "A workspace id"),
        ("workspace.run", "name") => new CommandArg("name", "string", false, null, null, null, null, "A workspace name"),
        ("teleprompter.speed", "wpm") => new CommandArg("wpm", "number", true, null, null, null, null, "Words a minute, 60 to 300"),
        ("teleprompter.jump", "sentences") => new CommandArg("sentences", "number", false, null, null, null, null, "Sentences to move (negative goes back)"),
        ("teleprompter.jump", "sections") => new CommandArg("sections", "number", false, null, null, null, null, "Sections to move (negative goes back)"),
        ("teleprompter.open", "name") => new CommandArg("name", "string", false, null, null, null, null, "The script's name in the library"),
        ("talk-timer.start", "minutes") => new CommandArg("minutes", "number", false, null, TalkTimerSettings.MinDurationMinutes, TalkTimerSettings.MaxDurationMinutes, null, "Talk length in minutes (the setting is used without it)"),
        ("talk-timer.toggle", "minutes") => new CommandArg("minutes", "number", false, null, TalkTimerSettings.MinDurationMinutes, TalkTimerSettings.MaxDurationMinutes, null, "Talk length in minutes when starting (the setting is used without it)"),
        ("talk-timer.adjust", "minutes") => new CommandArg("minutes", "number", true, null, -60, 60, null, "Minutes to add or subtract (-60 to 60, non-zero)"),
        ("desk-kvm.brightness", "value") => new CommandArg("value", "number", true, null, 0, 100, null, "Brightness percentage, 0 to 100"),
        ("desk-kvm.brightness", "display") => new CommandArg("display", "string", false, null, null, null, null, "Target display id, name substring, index, or all"),
        ("desk-kvm.contrast", "value") => new CommandArg("value", "number", true, null, 0, 100, null, "Contrast percentage, 0 to 100"),
        ("desk-kvm.contrast", "display") => new CommandArg("display", "string", false, null, null, null, null, "Target display id, name substring, index, or all"),
        ("desk-kvm.input", "source") => new CommandArg("source", "any", true, null, null, null, null, "Input source id, alias, hex (0x11), or decimal code"),
        ("desk-kvm.input", "display") => new CommandArg("display", "string", false, null, null, null, null, "Target display id, name substring, index, or all"),
        ("desk-kvm.host", "channel") => new CommandArg("channel", "number", true, null, 1, 3, null, "Paired Easy-Switch host channel, 1 to 3"),
        ("desk-kvm.host", "device") => new CommandArg("device", "string", false, null, null, null, null, "Optional Logitech device kind or name filter"),
        ("desk-kvm.preset", "id") => new CommandArg("id", "string", false, null, null, null, null, "A Desk KVM preset id"),
        ("desk-kvm.preset", "name") => new CommandArg("name", "string", false, null, null, null, null, "A Desk KVM preset name"),
        ("teleprompter.open", "id") => new CommandArg("id", "string", false, null, null, null, null, "The script's id"),
        ("teleprompter.load", "file") => new CommandArg("file", "string", false, null, null, null, null, "The full path of the file to read"),
        ("teleprompter.load", "text") => new CommandArg("text", "string", false, null, null, null, null, "The script's text (at most 1 MB)"),
        ("teleprompter.load", "title") => new CommandArg("title", "string", false, null, null, null, null, "A title for the script"),
        (_, "scope") when command.StartsWith("audio.", StringComparison.Ordinal) => new CommandArg("scope", "string", false, new[] { "input", "output" }, null, null, null, "input (the microphone, the default) or output"),
        ("audio.output" or "audio.input", "device") => new CommandArg("device", "string", true, null, null, null, null, "A device name or id"),
        (_, "device") when command.StartsWith("audio.", StringComparison.Ordinal) => new CommandArg("device", "string", false, null, null, null, null, "A device name or id (the default device without it)"),
        ("scene.on", "id") => new CommandArg("id", "string", false, null, null, null, null, "A scene id"),
        ("scene.on", "name") => new CommandArg("name", "string", false, null, null, null, null, "A scene name"),
        ("scene.toggle", "id") => new CommandArg("id", "string", false, null, null, null, null, "A scene id"),
        ("scene.toggle", "name") => new CommandArg("name", "string", false, null, null, null, null, "A scene name"),
        _ => new CommandArg(name, "any"),
    };

    private static Task<RouteResult> Commands(RouteContext ctx)
    {
        var all = BuiltInCommands.Concat(ctx.S.Catalog.Commands.Select(c => c.Descriptor)).ToList();
        return RouteResult.Ok(new JsonObject { ["items"] = new JsonArray(all.Select(c => (JsonNode?)c.ToJson()).ToArray()) });
    }

    private static async Task<RouteResult> RunCommand(RouteContext ctx)
    {
        var command = ctx.Body["command"] is JsonValue v && v.TryGetValue<string>(out var c) ? c.Trim() : null;
        if (string.IsNullOrEmpty(command)) return RouteResult.Fail(Failure.Invalid("The body needs a \"command\".", "missing-member", member: "command"));
        var all = BuiltInCommands.Select(d => (Descriptor: d, Runner: (CommandRunner?)null)).Concat(ctx.S.Catalog.Commands.Select(x => (x.Descriptor, x.Runner))).ToList();
        var found = all.FirstOrDefault(x => x.Descriptor.Id == command);
        if (found.Descriptor == null) return RouteResult.Fail(Failure.NotFound("command", command, $"Unknown command \"{command}\".", "Run perch commands to see them."));

        var args = new Dictionary<string, JsonNode?>();
        if (ctx.Body["args"] is JsonObject a) foreach (var kv in a) args[kv.Key] = kv.Value?.DeepClone();
        else if (ctx.Body["args"] != null) return RouteResult.Fail(Failure.Invalid("\"args\" is an object.", "bad-type", member: "args"));

        var problems = new List<JsonObject>();
        foreach (var kv in args)
        {
            var d = found.Descriptor.Args.FirstOrDefault(x => x.Name == kv.Key);
            if (d == null)
                return RouteResult.Fail(Failure.Invalid($"{command} has no argument \"{kv.Key}\".", "unknown-argument", member: "args." + kv.Key,
                    suggestion: Router.Closest(kv.Key, found.Descriptor.Args.Select(x => x.Name))));
            if (!TypeOk(d.Type, kv.Value)) return RouteResult.Fail(Failure.Invalid($"{kv.Key} is {(d.Type == "number" ? "a number" : "text")}.", "wrong-type", member: "args." + kv.Key));
        }
        foreach (var d in found.Descriptor.Args.Where(x => x.Required && !args.ContainsKey(x.Name)))
            return RouteResult.Fail(Failure.Invalid($"{command} needs {d.Name}.", "missing-argument", member: "args." + d.Name));
        foreach (var kv in args)
        {
            var d = found.Descriptor.Args.First(x => x.Name == kv.Key);
            if (d.Type == "number" && kv.Value is JsonValue nv && nv.TryGetValue<double>(out var n) && (d.Min != null && n < d.Min || d.Max != null && n > d.Max))
                problems.Add(Failure.Problem("args." + kv.Key, "out-of-range", $"{kv.Key} is from {d.Min} to {d.Max}.", null, d.Min, d.Max));
            if (d.Enum != null && kv.Value is JsonValue ev && ev.TryGetValue<string>(out var es) && !d.Enum.Contains(es))
                problems.Add(Failure.Problem("args." + kv.Key, "not-allowed", $"{kv.Key} is one of {string.Join(", ", d.Enum)}.", new JsonArray(d.Enum.Select(e => (JsonNode?)JsonValue.Create(e)).ToArray())));
        }
        if (problems.Count > 0) return RouteResult.Fail(Failure.Validation(problems[0]["message"]!.GetValue<string>(), problems.ToArray()));
        ctx.Require(found.Descriptor.Tier);

        var invocation = new AutomationInvocation(command, args);
        if (found.Runner == null && Automation.Problem(invocation) is { } problem)
            return RouteResult.Fail(Failure.Validation(problem, Failure.Problem("args", "invalid", problem)));
        var result = found.Runner != null ? await found.Runner(invocation).ConfigureAwait(false) : await ctx.Host.ExecuteAsync(invocation).ConfigureAwait(false);
        ctx.S.AfterCommand?.Invoke();
        if (!result.Ok)
        {
            var text = result.Error ?? "That did not work.";
            if (result.ServerFault) return RouteResult.Fail(new Failure(ErrorCode.Internal, text));
            if (result.Code != null && ErrorCodes.TryParse(result.Code, out var code))
                return RouteResult.Fail(code == ErrorCode.NotFound ? Failure.NotFound(CommandKind(command), invocation.String("id") ?? invocation.String("name") ?? "", text) : new Failure(code, text));
            return RouteResult.Fail(Failure.Validation(text, Failure.Problem(command, "rejected", text)));
        }
        var data = new JsonObject { ["message"] = result.Message };
        if (result.Value != null) data["value"] = result.Value.DeepClone();
        data["state"] = (await ctx.Host.SnapshotAsync().ConfigureAwait(false)).ToJson();
        return RouteResult.Ok(data);
    }

    private static string CommandKind(string command) => command.Split('.')[0];

    private static bool TypeOk(string type, JsonNode? v) => type switch
    {
        "any" => true,
        "number" => v is JsonValue n && n.TryGetValue<double>(out _),
        "string" => v is JsonValue s && s.TryGetValue<string>(out _),
        _ => true,
    };

    // ---- schemas

    private static Task<RouteResult> SchemaList(RouteContext ctx) =>
        RouteResult.Ok(new JsonObject { ["items"] = new JsonArray(ctx.S.Catalog.Schemas.Keys.OrderBy(k => k, StringComparer.Ordinal).Select(k => (JsonNode?)JsonValue.Create(k)).ToArray()) });

    private static Task<RouteResult> Schema(RouteContext ctx)
    {
        var name = ctx.Param("name");
        if (name.EndsWith(".schema.json", StringComparison.Ordinal)) name = name[..^".schema.json".Length];
        if (!ctx.S.Catalog.Schemas.TryGetValue(name, out var json)) return RouteResult.Fail(Failure.NotFound("schema", name));
        return RouteResult.Ok((JsonObject)JsonNode.Parse(json())!);
    }

    // ---- events

    private static Task<RouteResult> Events(RouteContext ctx)
    {
        long? since = null;
        var raw = ctx.Q("since") ?? ctx.Request.Header("Last-Event-ID");
        if (raw != null)
        {
            if (!long.TryParse(raw, out var n) || n < 0) return RouteResult.Fail(Failure.Invalid("since is an event id.", "bad-query", member: "since"));
            since = n;
        }
        var hb = 15.0;
        if (ctx.Q("heartbeat") is { } h)
        {
            if (!double.TryParse(h, System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out hb) || hb < ctx.S.MinHeartbeatSeconds || hb > 60)
                return RouteResult.Fail(Failure.Invalid("heartbeat is from 5 to 60 seconds.", "bad-query", member: "heartbeat"));
        }
        var sub = ctx.Events.Open(since, EventFilter.Parse(ctx.Q("types")));
        if (sub == null) return RouteResult.Fail(Failure.BusyWith("Perch has too many event streams open.", null, 503));
        var revision = ctx.Revision.Current;
        return RouteResult.Streaming((write, ct) => EventStream.RunAsync(ctx.Events, sub, revision, V2Options.ApiVersion, hb, write, ct), sub.Dispose);
    }

    // ---- jobs

    private static Task<RouteResult> Jobs(RouteContext ctx)
    {
        var state = ctx.Q("state"); var kind = ctx.Q("kind");
        if (state != null && state is not ("accepted" or "running" or "succeeded" or "failed" or "cancelled"))
            return RouteResult.Fail(Failure.Validation("state is accepted, running, succeeded, failed or cancelled.", Failure.Problem("state", "not-allowed", "state is accepted, running, succeeded, failed or cancelled.", new JsonArray("accepted", "running", "succeeded", "failed", "cancelled"))));
        var limit = ctx.QInt("limit", 200, 1, 1000);
        var items = ctx.Jobs.List(state, kind).Take(limit).Select(j => (JsonNode?)j).ToArray();
        return RouteResult.Ok(new JsonObject { ["items"] = new JsonArray(items) });
    }

    private static Task<RouteResult> Job(RouteContext ctx) =>
        ctx.Jobs.Get(ctx.Param("id")) is { } j ? RouteResult.Ok(j) : RouteResult.Fail(Failure.NotFound("job", ctx.Param("id")));

    private static async Task<RouteResult> Wait(RouteContext ctx)
    {
        var id = ctx.Param("id");
        var timeout = ctx.QInt("timeout", 30, 0, 120);
        long? since = null;
        if (ctx.Q("since") is { } s)
        {
            if (!long.TryParse(s, out var n) || n < 0) return RouteResult.Fail(Failure.Invalid("since is a job updateSeq.", "bad-query", member: "since"));
            since = n;
        }
        var (job, timedOut) = await ctx.Jobs.WaitAsync(id, TimeSpan.FromSeconds(timeout), since, CancellationToken.None).ConfigureAwait(false);
        if (job == null) return RouteResult.Fail(Failure.NotFound("job", id));
        ctx.TimedOut = timedOut;
        return RouteResult.Ok(job);
    }

    private static Task<RouteResult> Cancel(RouteContext ctx) =>
        ctx.Jobs.Cancel(ctx.Param("id")) is { } j ? RouteResult.Ok(j) : RouteResult.Fail(Failure.NotFound("job", ctx.Param("id")));
}
