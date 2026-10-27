using System.Security.Cryptography;
using System.Text.Json.Nodes;

namespace Perch.Pointer.Core.V2;

/// <summary>An optional host service: adds the platform's own members to <c>/v2/state</c> (the break timer, running macros).</summary>
public interface IStateExtension { void Extend(JsonObject state); }

/// <summary>
/// The assembled API v2 for one app run: the job registry, the event bus, the config revision, the idempotency store and the router built from the modules.
/// The transport asks the router; areas and event sources use the pieces.
/// </summary>
public sealed class V2Runtime
{
    private Func<string> token = () => "";
    private Func<int> port = () => 0;

    private V2Runtime(V2Services services, Router router) { Services = services; Router = router; }

    public V2Services Services { get; }
    public Router Router { get; }
    public JobRegistry Jobs => Services.Jobs;
    public EventBus Events => Services.Events;
    public ConfigRevision Revision => Services.Revision;
    public ModuleCatalog Catalog => Services.Catalog;
    /// <summary>The path of an automation.json left behind by a Perch that is gone, found when the server started (doctor reports it).</summary>
    public string? StaleDiscoveryFile { get => Services.StaleDiscoveryFile; set => Services.StaleDiscoveryFile = value; }

    public static V2Runtime Create(IV2Host host, IEnumerable<IAutomationModule>? modules = null, IClock? clock = null, TimeSpan? authDelay = null,
        Action<string>? log = null, Func<string>? requestIds = null, Func<string>? jobIds = null, string? busEpoch = null, string? revisionEpoch = null, TimeSpan? handlerTimeout = null,
        long revisionStart = 1, int eventsRetained = EventBus.DefaultRing, int? maxBodyBytes = null, int? maxV1BodyBytes = null)
    {
        clock ??= SystemClock.Instance;
        var catalog = new ModuleCatalog();
        foreach (var m in modules ?? AutomationModules.All())
        {
            catalog.ModuleIds.Add(m.Id);
            m.Register(new ModuleBuilder(catalog, m.Id));
        }
        var jobs = new JobRegistry(clock, jobIds);
        var events = new EventBus(clock, busEpoch, eventsRetained);
        var revision = new ConfigRevision(revisionEpoch, revisionStart);
        var services = new V2Services
        {
            Host = host, Clock = clock, Jobs = jobs, Events = events, Revision = revision, Idempotency = new IdempotencyStore(clock), Catalog = catalog,
            NewRequestId = requestIds ?? (() => "r_" + Convert.ToHexString(RandomNumberGenerator.GetBytes(6)).ToLowerInvariant()),
        };
        V2Runtime? self = null;
        var options = new V2Options
        {
            Token = () => self!.token(), Port = () => self!.port(), Log = log,
            AuthFailureDelay = authDelay ?? TimeSpan.FromMilliseconds(250), HandlerTimeout = handlerTimeout ?? TimeSpan.FromSeconds(30),
            MaxBodyBytes = maxBodyBytes ?? V2Options.DefaultMaxBody, MaxV1BodyBytes = maxV1BodyBytes ?? V2Options.DefaultMaxV1Body,
        };
        var router = new Router(services, options);
        services.Router = router;
        self = new V2Runtime(services, router);
        jobs.Updated = job => events.Publish("job.updated", new JsonObject { ["job"] = job });
        return self;
    }

    /// <summary>The server tells the runtime where it listens and which token it expects.</summary>
    public void Bind(Func<string> tokenProvider, Func<int> portProvider)
    {
        token = tokenProvider; port = portProvider;
        Services.Port = portProvider();
        Services.TokenProvider = tokenProvider;
    }

    /// <summary>The shared config changed (whatever caused it): bump the revision and publish <c>setting.changed</c>.</summary>
    public string ConfigChanged(string source = "unknown", IEnumerable<string>? keys = null) => Services.ConfigChanged(source, keys);
}
