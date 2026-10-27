using System.Globalization;
using System.Text.Json.Nodes;

namespace Perch.Pointer.Core.V2;

/// <summary>
/// The extras area (docs/cli-api-v2.md section 9.1): Keep Awake schedules and status, backups, sync, history snapshots, health, Home quick actions, Mirror cameras and the break timer.
/// The routes and every rule are pure; the platform host (<see cref="IExtrasHost"/>) does the system calls. With no host the module is a stub that reports <c>available: false</c>, which
/// is what the conformance suite's default fixture and a build without these features get. Mirrors ExtrasModule.swift.
/// </summary>
public sealed class ExtrasModule : IAutomationModule
{
    private readonly IExtrasHost? given;
    /// <summary>The app's own host, set once when the app starts (before the runtime is built). A host given to the constructor wins.</summary>
    public static IExtrasHost? Default { get; set; }

    public ExtrasModule() { }
    public ExtrasModule(IExtrasHost host) { given = host; }

    public string Id => "extras";
    private IExtrasHost? Current => given ?? Default;

    internal static readonly string[] FeatureNames = { "keepAwake", "backup", "sync", "history", "health", "home", "mirror", "breakTimer" };

    public void Register(ModuleBuilder b)
    {
        b.Area(() => Current == null ? new Capability(false, "The extras area is not built yet.") : new Capability(true));
        if (Current == null) return;
        foreach (var name in FeatureNames)
        {
            var feature = name;
            b.Feature("extras." + feature, () => Current is { } h && h.Unavailable.TryGetValue(feature, out var why) ? new Capability(false, why) : new Capability(true));
        }
        b.JobKind("backup.create"); b.JobKind("backup.restore"); b.JobKind("sync.now"); b.JobKind("history.restore");
        b.EventType("home.changed"); b.EventType("sync.changed"); b.EventType("backup.created");
        new ExtrasRoutes(this).Register(b);
    }

    internal IExtrasHost? HostFor(RouteContext ctx) => given ?? ctx.Host.Service<IExtrasHost>() ?? Default;
}

/// <summary>What the routes need, kept apart so the tests can drive it with a fake host.</summary>
internal sealed partial class ExtrasRoutes
{
    private readonly ExtrasModule module;
    public ExtrasRoutes(ExtrasModule module) { this.module = module; }

    private void Add(ModuleBuilder b, string method, string pattern, Tier tier, Func<RouteContext, RouteResult> handler, string[]? body = null, bool bodyRequired = false, bool dryRun = false,
        bool revisioned = false, bool async = false) =>
        b.Route(new RouteDef { Method = method, Pattern = pattern, Tier = tier, Handler = ctx => Task.FromResult(handler(ctx)), BodyMembers = body, BodyRequired = bodyRequired, DryRun = dryRun, Revisioned = revisioned, Async = async });

    public void Register(ModuleBuilder b)
    {
        // Keep Awake
        Add(b, "GET", "/v2/keep-awake", Tier.Safe, KeepAwakeStatus);
        Add(b, "GET", "/v2/keep-awake/schedules", Tier.Safe, ScheduleList, revisioned: true);
        Add(b, "POST", "/v2/keep-awake/schedules", Tier.Guarded, ScheduleAdd, new[] { "text", "days", "from", "to", "enabled" }, bodyRequired: true, dryRun: true, revisioned: true);
        Add(b, "PATCH", "/v2/keep-awake/schedules/{id}", Tier.Guarded, ScheduleSet, new[] { "days", "from", "to", "enabled" }, bodyRequired: true, dryRun: true, revisioned: true);
        Add(b, "DELETE", "/v2/keep-awake/schedules/{id}", Tier.Guarded, ScheduleRemove, dryRun: true, revisioned: true);
        // Backup
        Add(b, "GET", "/v2/backups", Tier.Safe, BackupList);
        Add(b, "GET", "/v2/backups/{ref}", Tier.Safe, BackupShow);
        Add(b, "POST", "/v2/backups", Tier.Guarded, BackupCreate, Array.Empty<string>(), async: true);
        Add(b, "POST", "/v2/backups/{ref}/restore", Tier.Destructive, BackupRestore, Array.Empty<string>(), dryRun: true, async: true);
        // Sync
        Add(b, "GET", "/v2/sync", Tier.Safe, SyncStatus);
        Add(b, "POST", "/v2/sync:now", Tier.Guarded, SyncNow, Array.Empty<string>(), async: true);
        // History
        Add(b, "GET", "/v2/history", Tier.Safe, HistoryList);
        Add(b, "GET", "/v2/history/{device}", Tier.Safe, HistoryDevice);
        Add(b, "GET", "/v2/history/{device}/{snapshot}", Tier.Safe, HistoryShow);
        Add(b, "POST", "/v2/history/{device}", Tier.Guarded, HistorySave, new[] { "note" });
        Add(b, "POST", "/v2/history/{device}/{snapshot}/restore", Tier.Destructive, HistoryRestore, Array.Empty<string>(), dryRun: true, async: true);
        // Health
        Add(b, "GET", "/v2/health", Tier.Safe, HealthList);
        Add(b, "GET", "/v2/health/{device}", Tier.Safe, HealthShow);
        // Home
        Add(b, "GET", "/v2/home/quick-actions", Tier.Safe, HomeShow, revisioned: true);
        Add(b, "PUT", "/v2/home/quick-actions", Tier.Guarded, HomeSet, new[] { "ids" }, bodyRequired: true, dryRun: true, revisioned: true);
        Add(b, "POST", "/v2/home/quick-actions:reset", Tier.Guarded, HomeReset, Array.Empty<string>(), dryRun: true, revisioned: true);
        // Mirror and the break timer
        Add(b, "GET", "/v2/mirror/cameras", Tier.Safe, MirrorCameras);
        Add(b, "GET", "/v2/break", Tier.Safe, BreakStatus);
    }

    // ---- helpers shared by the feature files

    private IExtrasHost Host(RouteContext ctx) =>
        module.HostFor(ctx) ?? throw Failure.Unsupported("extras", ctx.Host.Platform, "The extras area is not available in this build.").Throw();

    private static string Source(RouteContext ctx) => ctx.Request.Header("X-Perch-Client") == "cli" ? "cli" : "api";

    /// <summary>The host, after the refusal for a feature this build does not have.</summary>
    private IExtrasHost Feature(string feature, RouteContext ctx)
    {
        var host = Host(ctx);
        if (host.Unavailable.TryGetValue(feature, out var why)) throw Failure.Unsupported("extras." + feature, ctx.Host.Platform, why).Throw();
        return host;
    }

    /// <summary><c>{items, next?}</c> with <c>limit</c> and <c>cursor</c> (an offset) from the query.</summary>
    private static RouteResult Page(RouteContext ctx, IReadOnlyList<JsonNode?> items, JsonObject? extra = null)
    {
        var limit = 200;
        if (ctx.Q("limit") is { } l)
        {
            if (!int.TryParse(l, NumberStyles.Integer, CultureInfo.InvariantCulture, out limit) || limit < 1 || limit > 1000)
                throw Failure.Invalid("limit is a whole number from 1 to 1000.", "out-of-range", member: "limit").Throw();
        }
        var start = 0;
        if (ctx.Q("cursor") is { } c)
        {
            if (!int.TryParse(c, NumberStyles.Integer, CultureInfo.InvariantCulture, out start) || start < 0)
                throw Failure.Invalid("cursor is the value a previous reply gave as next.", "bad-cursor", member: "cursor").Throw();
        }
        var o = extra ?? new JsonObject();
        o["items"] = new JsonArray(items.Skip(start).Take(limit).ToArray());
        if ((long)start + limit < items.Count) o["next"] = (start + limit).ToString(CultureInfo.InvariantCulture);
        return RouteResult.Ok(o);
    }

    /// <summary>A time as the host clock writes it: ISO 8601 in the clock's offset.</summary>
    private static string Stamp(RouteContext ctx, DateTimeOffset date) => Iso.Format(date.ToOffset(ctx.Clock.Now.Offset));
    private static JsonNode? StampOrNull(RouteContext ctx, DateTimeOffset? date) => date is { } d ? JsonValue.Create(Stamp(ctx, d)) : null;

    private static Failure TimeBusy() => Failure.BusyWith("Perch's main thread did not answer in time.");

    private static string Plural(int n, string noun) => $"{n} {noun}{(n == 1 ? "" : "s")}";

    private static JsonArray Strings(IEnumerable<string> items) => new(items.Select(s => (JsonNode?)JsonValue.Create(s)).ToArray());

    /// <summary>The text of a body member that must be text, or null when it is absent.</summary>
    private static string? Text(JsonObject body, string member)
    {
        if (!body.ContainsKey(member)) return null;
        return J.Str(body[member]) ?? throw Failure.Invalid($"{member} must be text.", "wrong-type", member: member).Throw();
    }

    /// <summary>A refusal to carry on when the job asked for a state the host cannot answer in time: the failure of an edit that did not apply.</summary>
    private static void EditResult(ExtrasEdit outcome, string what, string again)
    {
        switch (outcome)
        {
            case ExtrasEdit.Applied: return;
            case ExtrasEdit.Declined:
                throw new Failure(ErrorCode.Conflict, $"The {what} changed while it was being edited. Nothing was changed.", new JsonObject { ["reason"] = "changed" }, again).Throw();
            default: throw TimeBusy().Throw();
        }
    }
}
