using System.Text.Json.Nodes;

namespace Perch.Pointer.Core.V2;

// Module registration (contract section 15). An area (settings, workspaces, macros, devices, windows, diagnostics, extras) is one IAutomationModule that
// hands the core everything it contributes through a ModuleBuilder. The core does the rest: auth, Host and Origin, limits, tier and confirm checks,
// the envelope, statuses, request ids, revision and If-Match, idempotency and logging. Adding an area is one new file and one line in AutomationModules.

public delegate Task<RouteResult> RouteHandler(RouteContext ctx);

/// <summary>One route an area contributes. Patterns use {name} for one path segment; a colon segment (<c>workspaces:export</c>) is a collection-level verb.</summary>
public sealed class RouteDef
{
    public required string Method { get; init; }
    public required string Pattern { get; init; }
    public Tier Tier { get; init; } = Tier.Safe;
    public required RouteHandler Handler { get; init; }
    public string Summary { get; init; } = "";
    /// <summary>The route starts a job: the reply is 202 with the job and a Location header (or 200 with the finished job when <c>?wait=</c> was enough).</summary>
    public bool Async { get; init; }
    /// <summary>Accepts <c>?dryRun=true</c>.</summary>
    public bool DryRun { get; init; }
    /// <summary>A config-backed resource: GETs carry an ETag and writes honour If-Match.</summary>
    public bool Revisioned { get; init; }
    /// <summary>A stream or long poll: not subject to the 30 second handler limit.</summary>
    public bool LongRunning { get; init; }
    /// <summary>The members the JSON body may have. Any other top-level member is <c>invalid-argument</c>. Null means no check.</summary>
    public string[]? BodyMembers { get; init; }
    /// <summary>A body is required (an empty request is <c>invalid-argument</c> with reason body-required).</summary>
    public bool BodyRequired { get; init; }
    /// <summary>The query parameters the route understands (the global ones dryRun, confirm, wait, limit, cursor, fuzzy, exact are always allowed). Null means no check.</summary>
    public string[]? QueryParams { get; init; }
    /// <summary>Raises the tier from the request itself (an import with onConflict=replace is destructive).</summary>
    public Func<RouteContext, Tier>? Escalation { get; init; }
    public string Area { get; internal set; } = "";
    internal string[] Segments => segments ??= Pattern.Split('/', StringSplitOptions.RemoveEmptyEntries);
    private string[]? segments;
}

/// <summary>What a handler returns: data, a job, a typed failure, or a stream.</summary>
public sealed class RouteResult
{
    public JsonObject? Data { get; private init; }
    public JobHandle? Job { get; private init; }
    public Failure? Failure { get; private init; }
    public Func<Func<string, CancellationToken, Task>, CancellationToken, Task>? Stream { get; private init; }
    public Action? OnStreamClosed { get; private init; }
    public int? Status { get; private init; }
    public Dictionary<string, string> Headers { get; } = new();

    public static RouteResult Ok(JsonObject data, int? status = null) => new() { Data = data, Status = status };
    public static RouteResult Accepted(JobHandle job) => new() { Job = job };
    public static RouteResult Fail(Failure failure) => new() { Failure = failure };
    public static RouteResult Streaming(Func<Func<string, CancellationToken, Task>, CancellationToken, Task> pump, Action? onClosed = null) => new() { Stream = pump, OnStreamClosed = onClosed };
    public static implicit operator Task<RouteResult>(RouteResult r) => Task.FromResult(r);
}

/// <summary>Everything a handler may use, apart from the request itself.</summary>
public sealed class V2Services
{
    public required IV2Host Host { get; init; }
    public required IClock Clock { get; init; }
    public required JobRegistry Jobs { get; init; }
    public required EventBus Events { get; init; }
    public required ConfigRevision Revision { get; init; }
    public required IdempotencyStore Idempotency { get; init; }
    public required ModuleCatalog Catalog { get; init; }
    public required Func<string> NewRequestId { get; init; }
    public int Port { get; set; }
    /// <summary>The automation token this Perch serves (set by <see cref="V2Runtime.Bind"/>). Read only to take it out of text that leaves the app (the log tail).</summary>
    public Func<string>? TokenProvider { get; set; }
    public Router? Router { get; set; }
    /// <summary>The shortest event heartbeat a client may ask for (contract: 5 seconds). Tests lower it.</summary>
    public double MinHeartbeatSeconds { get; set; } = 5;
    /// <summary>An automation.json left by a Perch that is gone, found when the server started (doctor reports it).</summary>
    public string? StaleDiscoveryFile { get; set; }
    /// <summary>Called after a command ran (so the app can look for feature changes at once).</summary>
    public Action? AfterCommand { get; set; }

    /// <summary>The shared config changed (whatever caused it): bump the revision and publish <c>setting.changed</c>. Returns the new revision.</summary>
    public string ConfigChanged(string source = "unknown", IEnumerable<string>? keys = null)
    {
        var revision = Revision.Bump();
        Events.Publish("setting.changed", new JsonObject
        {
            ["keys"] = new JsonArray((keys ?? Array.Empty<string>()).Select(k => (JsonNode?)JsonValue.Create(k)).ToArray()),
            ["scope"] = new JsonObject { ["kind"] = "global" }, ["revision"] = revision, ["source"] = source,
        });
        return revision;
    }
}

/// <summary>The request context a handler receives (contract section 15.1).</summary>
public sealed class RouteContext
{
    public RouteContext(ApiRequest request, RouteDef route, IReadOnlyDictionary<string, string> routeParams, JsonObject body, V2Services services)
    {
        Request = request; Route = route; Params = routeParams; Body = body; S = services;
        Tier = route.Tier; Channel = request.Channel;
    }

    public ApiRequest Request { get; }
    public RouteDef Route { get; }
    /// <summary>The percent-decoded values of the {name} segments.</summary>
    public IReadOnlyDictionary<string, string> Params { get; }
    /// <summary>The JSON body as an object (empty when there was none).</summary>
    public JsonObject Body { get; }
    public V2Services S { get; }
    public Channel Channel { get; }
    /// <summary>The tier this request is running at: the route's, raised by an escalation or by <see cref="Require"/>.</summary>
    public Tier Tier { get; internal set; }
    public bool Confirm { get; internal set; }
    /// <summary>Change nothing and describe what would change. Set when the client sent <c>dryRun=true</c>, and by the router for an unconfirmed destructive request.</summary>
    public bool DryRun { get; internal set; }
    /// <summary>True while the router is only asking for the plan of a destructive request that has not been confirmed.</summary>
    public bool PreviewOnly { get; internal set; }
    public string? IfMatch => Request.Header("If-Match");
    public string? IdempotencyKey => Request.Header("Idempotency-Key");

    /// <summary>For a destructive request: what would happen, in plain sentences. The router puts them in <c>needs-confirmation</c>.</summary>
    public List<string> Effects { get; } = new();
    /// <summary>How to undo it ("Settings, Undo"), or null.</summary>
    public string? UndoNote { get; set; }
    /// <summary>How the {ref} was resolved; the router puts it in <c>meta.matched</c>.</summary>
    public string? Matched { get; set; }
    public List<string> Warnings { get; } = new();
    /// <summary>A wait that returned before the job finished (<c>meta.timedOut</c>).</summary>
    public bool TimedOut { get; set; }

    public IV2Host Host => S.Host;
    public IClock Clock => S.Clock;
    public JobRegistry Jobs => S.Jobs;
    public EventBus Events => S.Events;
    public ConfigRevision Revision => S.Revision;

    public string? Q(string name) => Request.Query.TryGetValue(name, out var v) ? v : null;
    public bool QBool(string name) => Q(name) is { } v && Automation.ParseBool(v) == true;
    public bool Fuzzy => QBool("fuzzy");
    public bool Exact => QBool("exact");

    public string Param(string name) => Params[name];

    /// <summary>A query integer in a range, or the default. A bad one is <c>invalid-argument</c>.</summary>
    public int QInt(string name, int dflt, int min, int max)
    {
        if (Q(name) is not { } v) return dflt;
        if (!int.TryParse(v, System.Globalization.NumberStyles.Integer, System.Globalization.CultureInfo.InvariantCulture, out var n) || n < min || n > max)
            throw Failure.Invalid($"{name} is a whole number from {min} to {max}.", "bad-query", member: name).Throw();
        return n;
    }

    /// <summary>Resolve a {ref} with the lookup rule, honouring <c>fuzzy</c> and <c>exact</c>, and record how it matched.</summary>
    public T Resolve<T>(IEnumerable<T> items, string text, string kind, Func<T, string> id, Func<T, string?> name)
    {
        var m = Ref.Resolve(items, text, kind, id, name, Fuzzy, Exact);
        Matched = m.HowName;
        return m.Item;
    }

    /// <summary>
    /// Raise the tier before doing something that needs more (a setting key that is guarded, an import that replaces). The channel is checked; a destructive
    /// tier without <c>confirm</c> stops with <c>needs-confirmation</c> carrying <see cref="Effects"/>, the given plan and <see cref="UndoNote"/>.
    /// </summary>
    public void Require(Tier tier, JsonObject? plan = null)
    {
        if (tier > Tier) Tier = tier;
        if (TierPolicy.Check(Tier, Channel, Host.Switches) is { } denied) throw denied.Throw();
        if (Tier == Tier.Destructive && !Confirm && !DryRun) throw NeedsConfirmation(plan).Throw();
    }

    public Failure NeedsConfirmation(JsonObject? plan)
    {
        var d = new JsonObject
        {
            ["effects"] = new JsonArray(Effects.Select(e => (JsonNode?)JsonValue.Create(e)).ToArray()),
            ["plan"] = plan?.DeepClone() ?? new JsonObject(),
            ["undo"] = UndoNote == null ? null : JsonValue.Create(UndoNote),
        };
        return new Failure(ErrorCode.NeedsConfirmation, Effects.Count > 0 ? Effects[0] : "That needs confirming.", d, "Send confirm: true (the perch tool: --yes).");
    }
}

public sealed record CommandArg(string Name, string Type, bool Required = false, IReadOnlyList<string>? Enum = null, double? Min = null, double? Max = null, JsonNode? Default = null, string? Description = null)
{
    public JsonObject ToJson()
    {
        var o = new JsonObject { ["name"] = Name, ["type"] = Type, ["required"] = Required };
        if (Enum != null) o["enum"] = new JsonArray(Enum.Select(e => (JsonNode?)JsonValue.Create(e)).ToArray());
        if (Min != null) o["min"] = Min;
        if (Max != null) o["max"] = Max;
        if (Default != null) o["default"] = Default.DeepClone();
        if (Description != null) o["description"] = Description;
        return o;
    }
}

/// <summary>An RPC command for <c>/v2/commands</c> and <c>POST /v2/command</c>, with typed arguments.</summary>
public sealed record CommandDescriptor(string Id, string Title, Tier Tier, IReadOnlyList<CommandArg> Args, string Summary)
{
    public JsonObject ToJson() => new()
    {
        ["id"] = Id, ["title"] = Title, ["tier"] = Tiers.Name(Tier), ["summary"] = Summary,
        ["args"] = new JsonArray(Args.Select(a => (JsonNode?)a.ToJson()).ToArray()),
    };
}

public delegate Task<AutomationResult> CommandRunner(AutomationInvocation invocation);

public sealed record Capability(bool Available, string? Reason = null, string? Mode = null)
{
    public JsonObject ToJson()
    {
        var o = new JsonObject { ["available"] = Available };
        if (Reason != null) o["reason"] = Reason;
        if (Mode != null) o["mode"] = Mode;
        return o;
    }
}

public sealed record DoctorRemediation(string Hint, string? Command = null, string? OpenPane = null);

public sealed record DoctorCheck(string Id, string Status, string Title, string? Message = null, JsonObject? Details = null, DoctorRemediation? Remediation = null)
{
    public static DoctorCheck Pass(string id, string title, string? message = null) => new(id, "pass", title, message);
    public static DoctorCheck Warn(string id, string title, string message, DoctorRemediation? fix = null) => new(id, "warn", title, message, null, fix);
    public static DoctorCheck Fail(string id, string title, string message, DoctorRemediation? fix = null) => new(id, "fail", title, message, null, fix);
    public static DoctorCheck Skip(string id, string title, string? message = null) => new(id, "skip", title, message);

    public JsonObject ToJson(string origin = "server")
    {
        var o = new JsonObject { ["id"] = Id, ["status"] = Status, ["title"] = Title };
        if (Message != null) o["message"] = Message;
        if (Details != null) o["details"] = Details.DeepClone();
        if (Remediation != null)
        {
            var r = new JsonObject { ["hint"] = Remediation.Hint };
            if (Remediation.Command != null) r["command"] = Remediation.Command;
            if (Remediation.OpenPane != null) r["openPane"] = Remediation.OpenPane;
            o["remediation"] = r;
        }
        o["origin"] = origin;
        return o;
    }
}

public sealed record DoctorContext(IV2Host Host, V2Services Services);

public delegate Task<IEnumerable<DoctorCheck>> DoctorCheckRunner(DoctorContext ctx);

/// <summary>Everything the modules have registered, read by the router, capabilities, doctor, commands and schema.</summary>
public sealed class ModuleCatalog
{
    public List<RouteDef> Routes { get; } = new();
    public List<(CommandDescriptor Descriptor, CommandRunner? Runner, string Area)> Commands { get; } = new();
    public List<(string Kind, string Area)> JobKinds { get; } = new();
    public List<(string Type, string Area)> EventTypes { get; } = new();
    public Dictionary<string, Func<Capability>> Areas { get; } = new();
    public Dictionary<string, Func<Capability>> Features { get; } = new();
    public Dictionary<string, Func<IV2Host, string>> Permissions { get; } = new();
    public List<(DoctorCheckRunner Run, string Area, int Order)> DoctorChecks { get; } = new();
    /// <summary>The check ids a runner declared (so <c>/v2/doctor?check=</c> can skip one that was not asked for, and know every id). Runners that did not declare any run every time.</summary>
    public Dictionary<DoctorCheckRunner, string[]> DoctorCheckIds { get; } = new();
    public Dictionary<string, Func<string>> Schemas { get; } = new();
    public List<string> ModuleIds { get; } = new();
}

/// <summary>The builder a module uses in <see cref="IAutomationModule.Register"/>.</summary>
public sealed class ModuleBuilder
{
    private readonly ModuleCatalog catalog;
    public string ModuleId { get; }
    internal ModuleBuilder(ModuleCatalog catalog, string moduleId) { this.catalog = catalog; ModuleId = moduleId; }

    public ModuleBuilder Route(RouteDef route) { route.Area = ModuleId; catalog.Routes.Add(route); return this; }

    public ModuleBuilder Get(string pattern, RouteHandler handler, string summary = "", bool revisioned = false, string[]? query = null, bool longRunning = false) =>
        Route(new RouteDef { Method = "GET", Pattern = pattern, Handler = handler, Summary = summary, Revisioned = revisioned, QueryParams = query, LongRunning = longRunning });

    public ModuleBuilder Post(string pattern, Tier tier, RouteHandler handler, string summary = "", string[]? body = null, bool async = false, bool dryRun = false, bool revisioned = false, Func<RouteContext, Tier>? escalation = null) =>
        Route(new RouteDef { Method = "POST", Pattern = pattern, Tier = tier, Handler = handler, Summary = summary, BodyMembers = body, Async = async, DryRun = dryRun, Revisioned = revisioned, Escalation = escalation });

    public ModuleBuilder Put(string pattern, Tier tier, RouteHandler handler, string summary = "", string[]? body = null, bool revisioned = true, bool dryRun = false, bool async = false) =>
        Route(new RouteDef { Method = "PUT", Pattern = pattern, Tier = tier, Handler = handler, Summary = summary, BodyMembers = body, Revisioned = revisioned, DryRun = dryRun, Async = async });

    public ModuleBuilder Patch(string pattern, Tier tier, RouteHandler handler, string summary = "", string[]? body = null, bool revisioned = true, bool dryRun = true) =>
        Route(new RouteDef { Method = "PATCH", Pattern = pattern, Tier = tier, Handler = handler, Summary = summary, BodyMembers = body, Revisioned = revisioned, DryRun = dryRun });

    public ModuleBuilder Delete(string pattern, Tier tier, RouteHandler handler, string summary = "", bool revisioned = true, bool dryRun = true) =>
        Route(new RouteDef { Method = "DELETE", Pattern = pattern, Tier = tier, Handler = handler, Summary = summary, Revisioned = revisioned, DryRun = dryRun });

    public ModuleBuilder Command(CommandDescriptor descriptor, CommandRunner? runner = null) { catalog.Commands.Add((descriptor, runner, ModuleId)); return this; }
    public ModuleBuilder JobKind(string kind) { catalog.JobKinds.Add((kind, ModuleId)); return this; }
    public ModuleBuilder EventType(string type) { catalog.EventTypes.Add((type, ModuleId)); return this; }
    /// <summary>This module's entry in <c>capabilities.areas</c>.</summary>
    public ModuleBuilder Area(Func<Capability> capability) { catalog.Areas[ModuleId] = capability; return this; }
    public ModuleBuilder Feature(string name, Func<Capability> capability) { catalog.Features[name] = capability; return this; }
    public ModuleBuilder Permission(string name, Func<IV2Host, string> state) { catalog.Permissions[name] = state; return this; }
    /// <summary>Add server checks to the doctor. Checks run in order of <paramref name="order"/>, then in the order modules were registered (the base checks use -100).</summary>
    public ModuleBuilder DoctorChecks(DoctorCheckRunner run, int order = 0, string[]? ids = null)
    {
        catalog.DoctorChecks.Add((run, ModuleId, order));
        if (ids != null) catalog.DoctorCheckIds[run] = ids;
        return this;
    }
    /// <summary>Serve a JSON Schema at <c>GET /v2/schema/{name}</c>.</summary>
    public ModuleBuilder Schema(string name, Func<string> json) { catalog.Schemas[name] = json; return this; }
}

public interface IAutomationModule
{
    /// <summary>The area name: core, settings, workspaces, macros, devices, windows, diagnostics or extras.</summary>
    string Id { get; }
    void Register(ModuleBuilder b);
}
