using System.Globalization;
using System.Text;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;
using Perch.Pointer.Core;
using Perch.Pointer.Core.V2;
using Perch.Pointer.Tests.V2;
using Xunit;
using Xunit.Abstractions;

namespace Perch.Pointer.Tests;

/// <summary>
/// Runs the language-neutral conformance cases in docs/conformance (contract section 16) against the pure router: no sockets. Every case file is its own test, so a
/// failure names the case and the step. The folder may be empty or half written: then there is one placeholder test that says so. Cases for an area this build has not
/// got yet (its capability is not available) and CLI cases (run by the tool's own tests with a scripted transport) are skipped with a message, not failed.
/// </summary>
public class AutomationV2ConformanceTests
{
    private readonly ITestOutputHelper log;
    public AutomationV2ConformanceTests(ITestOutputHelper log) { this.log = log; }

    private static string? Root()
    {
        var dir = AppContext.BaseDirectory;
        while (dir != null && !File.Exists(Path.Combine(dir, "docs", "cli-api-v2.md"))) dir = Path.GetDirectoryName(dir);
        return dir == null ? null : Path.Combine(dir, "docs", "conformance");
    }

    public static IEnumerable<object[]> Cases()
    {
        var root = Root();
        var files = root != null && Directory.Exists(root)
            ? Directory.EnumerateFiles(root, "*.json", SearchOption.AllDirectories)
                .Where(f => { var rel = Path.GetRelativePath(root, f).Replace('\\', '/'); return rel.StartsWith("cases/") || rel.StartsWith("cli/"); })
                .OrderBy(f => f, StringComparer.Ordinal).Select(f => Path.GetRelativePath(root, f).Replace('\\', '/')).ToList()
            : new List<string>();
        if (files.Count == 0) yield return new object[] { "(none)" };
        foreach (var f in files) yield return new object[] { f };
    }

    [Theory]
    [MemberData(nameof(Cases))]
    public async Task Case(string relative)
    {
        var root = Root();
        if (relative == "(none)") { log.WriteLine("No conformance cases found in docs/conformance yet: nothing to run. They are picked up as soon as they exist."); return; }
        var path = Path.Combine(root!, relative);
        JsonObject c;
        try { c = (JsonObject)JsonNode.Parse(File.ReadAllText(path))!; }
        catch (Exception e) { log.WriteLine($"Skipped {relative}: it is not readable yet ({e.Message}). Half-written?"); return; }

        var id = c["id"]?.GetValue<string>() ?? relative;
        if (c["kind"]?.GetValue<string>() == "cli") { log.WriteLine($"Skipped {id}: CLI cases are run by the tool's own tests with a scripted transport."); return; }
        if (c["platforms"] is JsonArray pl && !pl.Any(p => p?.GetValue<string>() == "windows")) { log.WriteLine($"Skipped {id}: not for Windows."); return; }

        // the host fixture
        JsonObject? fixture = null;
        if (c["host"]?.GetValue<string>() is { } hostName)
        {
            var hostFile = Path.Combine(root!, "hosts", hostName + ".json");
            if (!File.Exists(hostFile)) { log.WriteLine($"Skipped {id}: host fixture {hostName} does not exist yet."); return; }
            fixture = (JsonObject)JsonNode.Parse(File.ReadAllText(hostFile))!;
            if (c["hostPatch"] is JsonObject patch) fixture = MergePatch(fixture, patch);
        }

        var run = new Run(fixture);
        var area = c["area"]?.GetValue<string>() ?? "core";
        if (run.Runtime.Catalog.Areas.TryGetValue(area, out var cap) && !cap().Available)
        { log.WriteLine($"Skipped {id}: the {area} area is not built on Windows yet."); return; }

        var steps = (JsonArray)c["steps"]!;
        for (var i = 0; i < steps.Count; i++)
        {
            var step = (JsonObject)steps[i]!;
            var where = $"{id} step {i + 1}{(step["name"] != null ? " (" + step["name"] + ")" : "")}";
            if (step["advanceMs"] is { } adv) run.Clock.Advance(TimeSpan.FromMilliseconds(adv.GetValue<long>()));
            if (step["request"] is not JsonObject req) { log.WriteLine($"Skipped {where}: a CLI step."); continue; }
            await run.Step(req, (JsonObject)step["expect"]!, where, log);
        }
    }

    // ---- one run of a case

    private sealed class Run
    {
        public readonly FixedClock Clock;
        public readonly V2Runtime Runtime;
        private readonly string token;
        private readonly int port;
        private int requests, jobs;
        private readonly FakeWorkspacesHost? workspaces;
        private readonly FakeExtrasHost? extras;

        public Run(JsonObject? f)
        {
            var fx = new Fixture(f);
            token = fx.Token; port = fx.Port;
            Clock = new FixedClock(fx.Start);
            var devicesFake = fx.Raw["devices"] is JsonObject dv ? new FakeDevicesHost(dv) : null;                                // the devices area: a fake host built from the fixture's "devices" section (V2/DevicesTestSupport.cs)
            var modules = ExtrasConformance.Bind(Modules(fx, devicesFake), f, out extras);                                        // the extras area: a fake host built from the fixture's "extras" section (V2/FakeExtrasHost.cs)
            workspaces = WorkspacesConformance.Attach(f, modules, fx.Host);                           // the workspaces area: a fake host built from the fixture's "workspaces" section (V2/FakeWorkspacesHost.cs)
            Runtime = V2Runtime.Create(fx.Host, modules, Clock, TimeSpan.Zero, null,
                () => "r_" + Interlocked.Increment(ref requests).ToString("x12"), () => Interlocked.Increment(ref jobs).ToString("x32"),
                fx.Epoch, fx.Epoch, null, fx.RevisionStart, fx.EventsRetained, fx.BodyLimit, fx.V1BodyLimit);
            Runtime.Bind(() => token, () => port);
            workspaces?.Bind(Runtime);
            if (devicesFake != null) devicesFake.OnChange = () => Runtime.Revision.Bump();
            extras?.Attach(Runtime);
            if (fx.Host.Service<IMacrosHost>() is FakeMacrosHost fakeMacros) fakeMacros.OnChange = () => Runtime.Revision.Bump();      // a write the app makes bumps the config revision
        }

        private static List<IAutomationModule> Modules(Fixture fx, FakeDevicesHost? devices)
        {
            var settings = fx.Raw["settings"] as JsonObject;
            var all = FakeWindowsHost.Bind(AutomationModules.All(), fx.Raw).Select(m => m is SettingsModule && settings != null ? new SettingsModule(new FakeSettingsHost(settings)) : m is DevicesModule && devices != null ? new DevicesModule(devices) : m).ToList();
            if (fx.TestModule) all.Add(new ConformanceModule(fx));
            return all;
        }

        public async Task Step(JsonObject req, JsonObject expect, string where, ITestOutputHelper? log = null)
        {
            var channel = Tiers.ParseChannel(req["channel"]?.GetValue<string>()) ?? Channel.Token;
            var headers = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            if (channel is Channel.Token or Channel.None) headers["Host"] = $"127.0.0.1:{port}";      // links and shortcuts are not HTTP: no Host, no token
            if (channel == Channel.Token) headers["Authorization"] = "Bearer " + token;
            byte[] body = Array.Empty<byte>();
            if (req["body"] is { } b)
            {
                var text = b is JsonValue v && v.TryGetValue<string>(out var s) ? s : b.ToJsonString();
                body = Encoding.UTF8.GetBytes(text);
                headers["Content-Type"] = "application/json; charset=utf-8";
            }
            if (req["headers"] is JsonObject h)
                foreach (var kv in h)
                {
                    var value = kv.Value!.GetValue<string>();
                    if (value == "$absent") headers.Remove(kv.Key); else headers[kv.Key] = value;
                }
            var before = Runtime.Events.LastId;
            var res = await Runtime.Router.HandleAsync(ApiRequest.From(req["method"]!.GetValue<string>(), req["path"]!.GetValue<string>(), headers, body, channel));

            JsonNode? actualBody;
            if (res.Stream != null)
            {
                // A stream: what it sends in the first 150 ms. The body is {stream:[the events, as the data: lines carry them]}.
                var frames = new List<JsonNode?>();
                using var cts = new CancellationTokenSource(150);
                try { await res.Stream((t, _) => { foreach (var l in t.Split('\n')) if (l.StartsWith("data: ", StringComparison.Ordinal)) frames.Add(JsonNode.Parse(l[6..])); return Task.CompletedTask; }, cts.Token); } catch (OperationCanceledException) { }
                res.OnClosed?.Invoke();
                actualBody = new JsonObject { ["stream"] = new JsonArray(frames.ToArray()) };
            }
            else actualBody = res.Body.Length == 0 ? null : JsonNode.Parse(res.Body);

            var problems = new List<string>();
            if (expect["status"] is { } st && st.GetValue<int>() != res.Status) problems.Add($"status: expected {st}, got {res.Status}. Body: {res.Body}");
            if (expect["headers"] is JsonObject eh)
                foreach (var kv in eh)
                {
                    string? actual = res.Headers.TryGetValue(kv.Key, out var hv) ? hv : kv.Key.Equals("Content-Type", StringComparison.OrdinalIgnoreCase) ? res.ContentType : null;
                    if (Mismatch(kv.Value, actual == null ? null : JsonValue.Create(actual), "headers." + kv.Key) is { } m) problems.Add(m);
                }
            if (expect.ContainsKey("body") && Mismatch(expect["body"], actualBody, "body") is { } bm) problems.Add(bm + " Body: " + res.Body);
            if (expect["events"] is JsonArray ee)
            {
                using var sub = Runtime.Events.Open(before, EventFilter.All)!;
                var published = sub.Replay.Select(e => (JsonNode?)e.ToJson()).ToList();
                var from = 0;                                                                    // the expected events are an ordered subsequence of what was published
                for (var i = 0; i < ee.Count; i++)
                {
                    var found = false; string? last = null;
                    for (; from < published.Count && !found; from++)
                    {
                        last = Mismatch(ee[i], published[from], $"events[{i}]");
                        found = last == null;
                    }
                    if (!found) problems.Add(last ?? $"events[{i}]: expected an event, none was published (got {published.Count}).");
                }
            }
            Assert.True(problems.Count == 0, where + ":\n  " + string.Join("\n  ", problems));
        }
    }

    // ---- the host fixture (docs/conformance/hosts/*.json)

    internal sealed class Fixture
    {
        public readonly JsonObject Raw;
        public readonly string Token, Epoch;
        public readonly int Port, RevisionStart, EventsRetained, BodyLimit, V1BodyLimit;
        public readonly DateTimeOffset Start;
        public readonly bool TestModule;
        public readonly ConformanceHost Host;
        public readonly Dictionary<string, List<(string Id, string Name)>> Refs = new();

        public Fixture(JsonObject? f)
        {
            Raw = f ?? new JsonObject();
            Token = Raw["token"]?.GetValue<string>() ?? new string('a', 64);
            Port = Raw["port"]?.GetValue<int>() ?? 47615;
            Epoch = Raw["revisionEpoch"]?.GetValue<string>() ?? "c41e9a02";
            RevisionStart = Raw["revisionStart"]?.GetValue<int>() ?? 41;
            EventsRetained = Raw["eventsRetained"]?.GetValue<int>() ?? EventBus.DefaultRing;
            BodyLimit = Raw["bodyLimit"]?.GetValue<int>() ?? V2Options.DefaultMaxBody;
            V1BodyLimit = Raw["v1BodyLimit"]?.GetValue<int>() ?? V2Options.DefaultMaxV1Body;
            TestModule = Raw["testModule"]?.GetValue<bool>() ?? false;
            Start = Raw["clock"] is JsonValue cv && cv.TryGetValue<string>(out var cs) ? DateTimeOffset.Parse(cs, CultureInfo.InvariantCulture) : new DateTimeOffset(2026, 10, 27, 9, 0, 0, TimeSpan.FromHours(11));
            Host = new ConformanceHost(Raw);
            if (Raw["refs"] is JsonObject refs)
                foreach (var kv in refs) Refs[kv.Key] = ((JsonArray)kv.Value!).OfType<JsonObject>().Select(o => (o["id"]!.GetValue<string>(), o["name"]!.GetValue<string>())).ToList();
        }
    }

    /// <summary>The fake app the cases run against: what the fixture says the platform, version, switches, permissions and command results are.</summary>
    internal sealed class ConformanceHost : IV2Host, IDiagnosticsFacts
    {
        private readonly JsonObject f;
        public ConformanceHost(JsonObject fixture)
        {
            f = fixture;
            var sw = f["switches"] as JsonObject;
            Switches = new AutomationSwitches(sw?["enabled"]?.GetValue<bool>() ?? true, sw?["links"]?.GetValue<bool>() ?? true, sw?["linksAny"]?.GetValue<bool>() ?? false);
            MacrosConformance.Attach(Services, f);
        }

        public string Platform => f["platform"]?.GetValue<string>() ?? "windows";
        public string AppVersion => f["version"]?.GetValue<string>() ?? "9.9.9";
        public AutomationSwitches Switches { get; }
        /// <summary>The area services the fixture gives the modules (one line per area: the fake host of its <c>macros</c> or <c>workspaces</c> member, and so on).</summary>
        public readonly Dictionary<Type, object> Services = new();
        public T? Service<T>() where T : class => Services.TryGetValue(typeof(T), out var s) ? (T)s : null;

        public PlatformFacts Facts()
        {
            var problems = (f["configProblems"] as JsonArray)?.Select(p => p!.GetValue<string>()).ToList() ?? new List<string>();
            var facts = f["facts"] as JsonObject;
            return new PlatformFacts
            {
                ConfigPath = f["configPath"]?.GetValue<string>() ?? "/test/config.json", ConfigValid = problems.Count == 0, ConfigProblem = problems.FirstOrDefault(), ConfigProblems = problems,
                DisplayCount = f["displayCount"]?.GetValue<int>() ?? 1, ConnectedDevices = f["deviceCount"]?.GetValue<int>() ?? 1,
                Elevated = facts?["elevated"]?.GetValue<bool>(), LogiOptionsRunning = facts?["logiOptionsRunning"]?.GetValue<bool>(), MouseAssistantRunning = facts?["mouseAssistantRunning"]?.GetValue<bool>(),
                Permissions = (f["permissions"] as JsonObject)?.ToDictionary(kv => kv.Key, kv => kv.Value!.GetValue<string>()),
            };
        }

        // The facts the extra doctor checks and the log route read, from the fixture's "diagnostics" member. Absent means "cannot tell" (V2/FakeExtrasHost.cs).
        private ConformanceDiagnostics Diagnostics => new(f["diagnostics"] as JsonObject);
        public TokenFileFacts? TokenFileFacts() => Diagnostics.TokenFileFacts();
        public bool? InputEngineRunning() => Diagnostics.InputEngineRunning();
        public IReadOnlyList<DeviceAccessProblem>? DeviceAccessProblems() => Diagnostics.DeviceAccessProblems();
        public IReadOnlyList<DisplayLayoutFact>? DisplayFacts() => Diagnostics.DisplayFacts();
        public SyncReachabilityFact? SyncReachability() => Diagnostics.SyncReachability();
        public BackupFolderFacts? BackupFolderFacts() => Diagnostics.BackupFolderFacts();
        public DiskFacts? DiskFacts() => Diagnostics.DiskFacts();
        public string? LogPath() => Diagnostics.LogPath();
        public IReadOnlyList<string>? LogLines(int max) => Diagnostics.LogLines(max);

        public Task<AutomationState> SnapshotAsync() => Task.FromResult(new AutomationState
        {
            Version = AppVersion, Platform = Platform, Settings = new Dictionary<string, JsonNode?> { ["scroll.direction"] = JsonValue.Create("natural") },
        });

        public Task<AutomationResult> ExecuteAsync(AutomationInvocation inv)
        {
            if (f["commandResults"]?[inv.Command]?["error"] is JsonObject e)
            {
                var message = e["message"]?.GetValue<string>() ?? "That did not work.";
                return Task.FromResult(e["kind"]?.GetValue<string>() switch
                {
                    "failed" => AutomationResult.Failed(message), "busy" => AutomationResult.Busy(message), "notFound" or "not-found" => AutomationResult.Bad(message, "not-found"),
                    "invalid" => AutomationResult.Bad(message, "invalid-argument"), "validation" => AutomationResult.Bad(message, "validation-failed"),
                    "ambiguous" => AutomationResult.Bad(message, "ambiguous"), "permission" => AutomationResult.Bad(message, "permission-denied"), _ => AutomationResult.Bad(message),
                });
            }
            if (inv.Command == "setting.get") return Task.FromResult(AutomationResult.Done("scroll.direction is natural", JsonValue.Create("natural")));
            if (inv.Command == "action.run" && inv.String("id") == "nope") return Task.FromResult(AutomationResult.Bad("Unknown action \"nope\".", "not-found"));
            var verb = inv.Command[(inv.Command.IndexOf('.') + 1)..];
            return Task.FromResult(AutomationResult.Done(verb is "on" or "off" or "toggle" ? inv.Command.Replace('.', ' ') : "Ran " + inv.Command));
        }
    }

    /// <summary>The routes under /v2/_test the cases use (contract section 16): each raises one rule of the core so the cases can reach it without a real area.</summary>
    internal sealed class ConformanceModule : IAutomationModule
    {
        private readonly Fixture fx;
        private string configValue = "initial";
        public ConformanceModule(Fixture fixture) { fx = fixture; }
        public string Id => "conformance";

        public void Register(ModuleBuilder b)
        {
            b.Get("/v2/_test/fail/{code}", ctx =>
            {
                if (!ErrorCodes.TryParse(ctx.Param("code"), out var code)) return RouteResult.Fail(Failure.NotFound("code", ctx.Param("code")));
                return RouteResult.Fail(new Failure(code, "Test failure.", null, "This is a test."));
            });
            b.Get("/v2/_test/ref/{kind}/{ref}", ctx =>
            {
                if (!fx.Refs.TryGetValue(ctx.Param("kind"), out var items)) return RouteResult.Fail(Failure.NotFound("kind", ctx.Param("kind")));
                var m = ctx.Resolve(items, ctx.Param("ref"), ctx.Param("kind"), x => x.Id, x => x.Name);
                return RouteResult.Ok(new JsonObject { ["id"] = m.Id, ["name"] = m.Name });
            });
            b.Route(new RouteDef { Method = "POST", Pattern = "/v2/_test/strict", Handler = ctx => RouteResult.Ok((JsonObject)ctx.Body.DeepClone()), BodyMembers = new[] { "name" }, BodyRequired = true });
            b.Route(new RouteDef { Method = "POST", Pattern = "/v2/_test/open", Handler = ctx => RouteResult.Ok(new JsonObject { ["body"] = ctx.Body.DeepClone() }) });
            b.Route(new RouteDef { Method = "POST", Pattern = "/v2/_test/safe", Handler = ctx => RouteResult.Ok(new JsonObject { ["ran"] = "safe" }) });
            b.Route(new RouteDef { Method = "POST", Pattern = "/v2/_test/guarded", Tier = Tier.Guarded, Handler = ctx => RouteResult.Ok(new JsonObject { ["ran"] = "guarded" }) });
            b.Route(new RouteDef
            {
                Method = "POST", Pattern = "/v2/_test/destructive", Tier = Tier.Destructive, DryRun = true, BodyMembers = Array.Empty<string>(),
                Handler = ctx =>
                {
                    ctx.Effects.Add("Deletes the test thing."); ctx.UndoNote = "Settings, Undo";
                    var plan = new JsonObject { ["removes"] = new JsonObject { ["things"] = 1 } };
                    if (ctx.DryRun) { plan["dryRun"] = true; return RouteResult.Ok(plan); }
                    return RouteResult.Ok(new JsonObject { ["ran"] = "destructive", ["dryRun"] = false });
                },
            });
            b.Route(new RouteDef
            {
                Method = "POST", Pattern = "/v2/_test/import", Tier = Tier.Guarded, DryRun = true, BodyMembers = new[] { "onConflict" },
                Escalation = ctx => ctx.Body["onConflict"]?.GetValue<string>() == "replace" ? Tier.Destructive : Tier.Guarded,
                Handler = ctx =>
                {
                    var mode = ctx.Body["onConflict"]?.GetValue<string>() ?? "skip";
                    if (mode == "replace") ctx.Effects.Add("Replaces 1 existing item.");
                    return RouteResult.Ok(ctx.DryRun ? new JsonObject { ["dryRun"] = true } : new JsonObject { ["onConflict"] = mode });
                },
            });
            b.Route(new RouteDef
            {
                Method = "POST", Pattern = "/v2/_test/jobs", Async = true, BodyMembers = new[] { "kind", "target", "singleton" },
                Handler = ctx =>
                {
                    var t = ctx.Body["target"] as JsonObject;
                    var target = t == null ? null : new JobTarget(t["kind"]?.GetValue<string>() ?? "thing", t["id"]?.GetValue<string>() ?? "", t["name"]?.GetValue<string>());
                    return RouteResult.Accepted(ctx.Jobs.Begin(ctx.Body["kind"]?.GetValue<string>() ?? "test.job", target, ctx.Body["singleton"]?.GetValue<bool>() ?? false));
                },
            });
            b.Post("/v2/_test/jobs/{job}/drive", Tier.Safe, ctx =>
            {
                var h = ctx.Jobs.Handle(ctx.Param("job"));
                if (h == null) return RouteResult.Fail(Failure.NotFound("job", ctx.Param("job")));
                switch (ctx.Body["op"]?.GetValue<string>())
                {
                    case "start": h.Start(); break;
                    case "progress": h.Progress(ctx.Body["step"]?.GetValue<int>() ?? 0, ctx.Body["of"]?.GetValue<int>() ?? 0, ctx.Body["label"]?.GetValue<string>()); break;
                    case "item":
                    {
                        var item = new JsonObject { ["item"] = ctx.Body["item"]!.DeepClone(), ["outcome"] = ctx.Body["outcome"]!.DeepClone() };
                        if (ctx.Body["note"] != null) item["note"] = ctx.Body["note"]!.DeepClone();
                        h.Item(item); break;
                    }
                    case "finish": h.Finish(ctx.Body["result"] as JsonObject is { } r ? (JsonObject)r.DeepClone() : null); break;
                    case "fail":
                        h.Fail(new Failure(ErrorCodes.TryParse(ctx.Body["code"]?.GetValue<string>(), out var c) ? c : ErrorCode.Internal, ctx.Body["message"]?.GetValue<string>() ?? "The job failed.")); break;
                    case "check-cancel": break;
                    case "acknowledge-cancel": h.MarkCancelled(); break;
                    default: return RouteResult.Fail(Failure.Invalid("Unknown op.", "unknown-op", member: "op"));
                }
                return RouteResult.Ok(ctx.Jobs.Get(h.Id)!);
            }, body: new[] { "op", "step", "of", "label", "item", "outcome", "note", "result", "code", "message" });
            b.Post("/v2/_test/publish", Tier.Safe, ctx =>
            {
                var e = ctx.Events.Publish(ctx.Body["type"]!.GetValue<string>(), (JsonObject)ctx.Body["data"]!.DeepClone());
                return RouteResult.Ok(new JsonObject { ["id"] = e.Id });
            }, body: new[] { "type", "data" });
            b.Get("/v2/_test/config", ctx => RouteResult.Ok(new JsonObject { ["value"] = configValue }), revisioned: true);
            b.Put("/v2/_test/config", Tier.Guarded, ctx =>
            {
                configValue = ctx.Body["value"]?.GetValue<string>() ?? configValue;
                var revision = ctx.S.ConfigChanged("api", new[] { "test.value" });
                return RouteResult.Ok(new JsonObject { ["value"] = configValue, ["revision"] = revision });
            }, body: new[] { "value" });
        }
    }

    // ---- matching (contract section 16)

    internal static string? Mismatch(JsonNode? expected, JsonNode? actual, string path)
    {
        if (expected is JsonValue ev && ev.TryGetValue<string>(out var es) && es.StartsWith('$'))
        {
            var a = actual is JsonValue av && av.TryGetValue<string>(out var s) ? s : null;
            bool ok = true;
            if (es == "$absent") ok = actual == null;
            else if (es == "$any") ok = actual != null;
            else if (es == "$string") ok = a != null;
            else if (es == "$number") ok = actual is JsonValue nv && (nv.TryGetValue<double>(out _));
            else if (es == "$bool") ok = actual is JsonValue bv && bv.TryGetValue<bool>(out _);
            else if (es == "$uuid") ok = a != null && Guid.TryParse(a, out _);
            else if (es == "$iso8601") ok = a != null && DateTimeOffset.TryParse(a, CultureInfo.InvariantCulture, DateTimeStyles.None, out _) && Regex.IsMatch(a, @"^\d{4}-\d\d-\d\dT");
            else if (es == "$jobid") ok = a != null && Regex.IsMatch(a, "^j_[0-9a-f]{32}$");
            else if (es == "$requestid") ok = a != null && Regex.IsMatch(a, "^[A-Za-z0-9._-]{1,64}$");
            else if (es.StartsWith("$regex:", StringComparison.Ordinal)) ok = a != null && Regex.IsMatch(a, es["$regex:".Length..]);
            else if (es.StartsWith("$contains:", StringComparison.Ordinal)) ok = a != null && a.Contains(es["$contains:".Length..], StringComparison.Ordinal);
            else return null;       // a string that merely starts with $
            return ok ? null : $"{path}: expected {es}, got {actual?.ToJsonString() ?? "nothing"}.";
        }
        switch (expected)
        {
            case null: return actual == null ? null : $"{path}: expected null, got {actual.ToJsonString()}.";
            case JsonObject eo:
            {
                if (actual is not JsonObject ao) return $"{path}: expected an object, got {actual?.ToJsonString() ?? "nothing"}.";
                var exact = eo["$exact"]?.GetValue<bool>() == true;
                foreach (var kv in eo)
                {
                    if (kv.Key == "$exact") continue;
                    ao.TryGetPropertyValue(kv.Key, out var av);
                    if (kv.Value is JsonValue absent && absent.TryGetValue<string>(out var t) && t == "$absent") { if (av != null) return $"{path}.{kv.Key}: expected it to be absent."; continue; }
                    if (!ao.ContainsKey(kv.Key)) return $"{path}.{kv.Key}: missing.";
                    if (Mismatch(kv.Value, av, path + "." + kv.Key) is { } m) return m;
                }
                if (exact && ao.Any(kv => !eo.ContainsKey(kv.Key))) return $"{path}: has extra members {string.Join(", ", ao.Where(kv => !eo.ContainsKey(kv.Key)).Select(kv => kv.Key))}.";
                return null;
            }
            case JsonArray ea:
            {
                if (actual is not JsonArray aa) return $"{path}: expected an array, got {actual?.ToJsonString() ?? "nothing"}.";
                // ["$any"] is any array; a first element "$prefix" means the rest match the start of the array.
                if (ea.Count == 1 && ea[0] is JsonValue anyv && anyv.TryGetValue<string>(out var anys) && anys == "$any") return null;
                if (ea.Count > 0 && ea[0] is JsonValue pv && pv.TryGetValue<string>(out var ps) && ps == "$prefix")
                {
                    if (aa.Count < ea.Count - 1) return $"{path}: expected at least {ea.Count - 1} items, got {aa.Count}.";
                    for (var i = 1; i < ea.Count; i++) if (Mismatch(ea[i], aa[i - 1], $"{path}[{i - 1}]") is { } pm) return pm;
                    return null;
                }
                if (aa.Count != ea.Count) return $"{path}: expected {ea.Count} items, got {aa.Count}.";
                for (var i = 0; i < ea.Count; i++) if (Mismatch(ea[i], aa[i], $"{path}[{i}]") is { } m) return m;
                return null;
            }
            case JsonValue v:
            {
                if (actual is not JsonValue a) return $"{path}: expected {v.ToJsonString()}, got {actual?.ToJsonString() ?? "nothing"}.";
                if (v.TryGetValue<double>(out var dn) && a.TryGetValue<double>(out var an)) return dn == an ? null : $"{path}: expected {dn}, got {an}.";
                return v.ToJsonString() == a.ToJsonString() ? null : $"{path}: expected {v.ToJsonString()}, got {a.ToJsonString()}.";
            }
        }
        return null;
    }

    internal static JsonObject MergePatch(JsonObject target, JsonObject patch)
    {
        var result = (JsonObject)target.DeepClone();
        foreach (var kv in patch)
        {
            if (kv.Value == null) result.Remove(kv.Key);
            else if (kv.Value is JsonObject po && result[kv.Key] is JsonObject to) result[kv.Key] = MergePatch(to, po);
            else result[kv.Key] = kv.Value.DeepClone();
        }
        return result;
    }

    // ---- the runner's own matcher and merge rules

    [Fact]
    public void MatchersFollowContractSection16()
    {
        var actual = JsonNode.Parse("{\"ok\":true,\"data\":{\"jobId\":\"j_0b8d5e1c4a7f4e3c9d2a6b1f8e7c3a50\",\"n\":5,\"t\":\"2026-10-27T09:00:00+11:00\",\"extra\":1},\"meta\":{\"requestId\":\"r_3f9a1c20b7de\"}}");
        Assert.Null(Mismatch(JsonNode.Parse("{\"ok\":true,\"data\":{\"jobId\":\"$jobid\",\"n\":\"$number\",\"t\":\"$iso8601\"},\"meta\":{\"requestId\":\"$requestid\"}}"), actual, "b"));
        Assert.NotNull(Mismatch(JsonNode.Parse("{\"data\":{\"$exact\":true,\"n\":5}}"), actual, "b"));         // extra members are refused when $exact
        Assert.Null(Mismatch(JsonNode.Parse("{\"data\":{\"nope\":\"$absent\"}}"), actual, "b"));
        Assert.NotNull(Mismatch(JsonNode.Parse("{\"data\":{\"extra\":\"$absent\"}}"), actual, "b"));
        Assert.Null(Mismatch(JsonNode.Parse("{\"data\":{\"jobId\":\"$regex:^j_[0-9a-f]+$\"}}"), actual, "b"));
        Assert.Null(Mismatch(JsonNode.Parse("{\"data\":{\"jobId\":\"$contains:0b8d\"}}"), actual, "b"));
        Assert.Null(Mismatch(JsonNode.Parse("{\"ok\":\"$bool\"}"), actual, "b"));
        Assert.NotNull(Mismatch(JsonNode.Parse("{\"ok\":false}"), actual, "b"));
        Assert.Null(Mismatch(JsonNode.Parse("[1,\"$any\"]"), JsonNode.Parse("[1,{\"a\":1}]"), "arr"));
        Assert.NotNull(Mismatch(JsonNode.Parse("[1]"), JsonNode.Parse("[1,2]"), "arr"));
        Assert.Equal("{\"a\":{\"b\":2,\"c\":3},\"d\":4}", MergePatch((JsonObject)JsonNode.Parse("{\"a\":{\"b\":1,\"c\":3},\"x\":1}")!, (JsonObject)JsonNode.Parse("{\"a\":{\"b\":2},\"x\":null,\"d\":4}")!).ToJsonString());
    }

    [Fact]
    public async Task TheRunnerCanDriveACaseEndToEnd()
    {
        // A case written the way docs/conformance writes them, kept here so the runner is tested whatever is in that folder.
        var run = new Run(null);
        await run.Step((JsonObject)JsonNode.Parse("{\"method\":\"GET\",\"path\":\"/v2/nothing\"}")!,
            (JsonObject)JsonNode.Parse("{\"status\":404,\"body\":{\"ok\":false,\"error\":{\"code\":\"not-found\",\"message\":\"$string\"},\"meta\":{\"apiVersion\":\"2.0\",\"platform\":\"windows\",\"requestId\":\"r_000000000001\"}}}")!, "self 1");
        await run.Step((JsonObject)JsonNode.Parse("{\"method\":\"GET\",\"path\":\"/v2/state\",\"channel\":\"none\"}")!, (JsonObject)JsonNode.Parse("{\"status\":401,\"headers\":{\"WWW-Authenticate\":\"Bearer\"},\"body\":{\"error\":{\"code\":\"unauthorized\"}}}")!, "self 2");
        run.Runtime.Events.Publish("feature.changed", new JsonObject { ["feature"] = "focusDim", ["on"] = true });
        await run.Step((JsonObject)JsonNode.Parse("{\"method\":\"GET\",\"path\":\"/v2/events?since=1\"}")!,
            (JsonObject)JsonNode.Parse("{\"status\":200,\"body\":{\"stream\":[{\"type\":\"stream.hello\",\"data\":{\"epoch\":\"c41e9a02\",\"lastId\":2}},{\"type\":\"feature.changed\"}]}}")!, "self 3");
        await run.Step((JsonObject)JsonNode.Parse("{\"method\":\"GET\",\"path\":\"/v2/state\",\"headers\":{\"Host\":\"$absent\"}}")!, (JsonObject)JsonNode.Parse("{\"status\":403}")!, "self 4");
        await Assert.ThrowsAnyAsync<Exception>(() => run.Step((JsonObject)JsonNode.Parse("{\"method\":\"GET\",\"path\":\"/v2/state\"}")!, (JsonObject)JsonNode.Parse("{\"status\":418}")!, "self 5"));
    }

    [Fact]
    public void ArraysMatchByPrefixOrAnyLikeTheCasesWriteThem()
    {
        var actual = JsonNode.Parse("[{\"id\":\"a\",\"x\":1},{\"id\":\"b\"},{\"id\":\"c\"}]");
        Assert.Null(Mismatch(JsonNode.Parse("[\"$prefix\",{\"id\":\"a\"},{\"id\":\"b\"}]"), actual, "a"));
        Assert.NotNull(Mismatch(JsonNode.Parse("[\"$prefix\",{\"id\":\"b\"}]"), actual, "a"));
        Assert.Null(Mismatch(JsonNode.Parse("[\"$any\"]"), actual, "a"));
        Assert.NotNull(Mismatch(JsonNode.Parse("[{\"id\":\"a\"}]"), actual, "a"));
    }
}

/// <summary>
/// The golden help files (docs/conformance/golden/help/*.txt, contract section 16): every file is compared byte for byte with the help this tool renders for the command it names.
/// The folder may not exist yet; a file whose name matches no command is reported and skipped, not failed.
/// </summary>
public class HelpGoldenTests
{
    private readonly ITestOutputHelper log;
    public HelpGoldenTests(ITestOutputHelper log) { this.log = log; }

    public static IEnumerable<object[]> Files()
    {
        var dir = CliHelpTests_Root() is { } root ? Path.Combine(root, "docs", "conformance", "golden", "help") : null;
        var files = dir != null && Directory.Exists(dir) ? Directory.EnumerateFiles(dir, "*.txt").OrderBy(f => f, StringComparer.Ordinal).Select(Path.GetFileName).ToList() : new List<string?>();
        if (files.Count == 0) yield return new object[] { "(none)" };
        foreach (var f in files) yield return new object[] { f! };
    }

    private static string? CliHelpTests_Root()
    {
        var dir = AppContext.BaseDirectory;
        while (dir != null && !File.Exists(Path.Combine(dir, "docs", "cli-api-v2.md"))) dir = Path.GetDirectoryName(dir);
        return dir;
    }

    [Theory]
    [MemberData(nameof(Files))]
    public void Golden(string file)
    {
        if (file == "(none)") { log.WriteLine("No golden help files in docs/conformance/golden/help yet: nothing to compare."); return; }
        var table = Perch.Pointer.Core.Cli.CliTable.Default();
        var stem = Path.GetFileNameWithoutExtension(file).ToLowerInvariant();
        var expected = File.ReadAllText(Path.Combine(CliHelpTests_Root()!, "docs", "conformance", "golden", "help", file)).Replace("\r\n", "\n");
        string? actual = null;
        if (stem is "_top") actual = Perch.Pointer.Core.Cli.Help.Global(table);
        else
        {
            var cmd = table.Commands.FirstOrDefault(c => new[] { "-", "_", " ", "." }.Any(sep => string.Join(sep, c.Path).Equals(stem, StringComparison.OrdinalIgnoreCase)));
            if (cmd != null) actual = table.IsGroup(cmd) ? Perch.Pointer.Core.Cli.Help.ForGroup(table, cmd.Path) : Perch.Pointer.Core.Cli.Help.ForCommand(table, cmd);
        }
        Assert.True(actual != null, $"{file}: no command in this tool's table has that name.");
        if (actual != expected) log.WriteLine($"The help for {file} differs from the golden file. The Mac renderer writes the goldens; the layouts must be reconciled.");
        Assert.Equal(expected, actual);
    }

    /// <summary>The help topics (docs/conformance/golden/topics/&lt;topic&gt;.txt): `perch help &lt;topic&gt;` prints the same text on both platforms.</summary>
    [Theory]
    [InlineData("ids")] [InlineData("tiers")] [InlineData("jobs")] [InlineData("json")] [InlineData("event-stream")] [InlineData("scripting")] [InlineData("exit-codes")] [InlineData("automation")] [InlineData("settings")] [InlineData("profile")]
    public void TopicGolden(string topic)
    {
        var expected = File.ReadAllText(Path.Combine(CliHelpTests_Root()!, "docs", "conformance", "golden", "topics", topic + ".txt")).Replace("\r\n", "\n");
        Assert.Equal(expected, Perch.Pointer.Core.Cli.Help.Topic(topic));
    }

    /// <summary>The completion scripts (docs/conformance/golden/completion/&lt;shell&gt;.txt): the same text on both platforms, written by `tools/gen_automation_tables.py --golden`.</summary>
    [Theory]
    [InlineData("bash")]
    [InlineData("zsh")]
    [InlineData("fish")]
    [InlineData("powershell")]
    public void CompletionGolden(string shell)
    {
        var expected = File.ReadAllText(Path.Combine(CliHelpTests_Root()!, "docs", "conformance", "golden", "completion", shell + ".txt")).Replace("\r\n", "\n");
        Assert.Equal(expected, Perch.Pointer.Core.Cli.Completion.Generate(shell, Perch.Pointer.Core.Cli.CliTable.Default()));
    }
}
