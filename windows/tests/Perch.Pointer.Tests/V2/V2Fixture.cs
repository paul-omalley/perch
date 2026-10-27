using System.Text;
using System.Text.Json.Nodes;
using Perch.Pointer.Core;
using Perch.Pointer.Core.V2;
using Xunit;

namespace Perch.Pointer.Tests.V2;

/// <summary>A runtime wired for tests: fixed clock, counting ids, no auth delay, a fake host, and a TestModule with routes that exercise every router rule.</summary>
internal sealed class V2Fixture
{
    public const string Token = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";
    public const int Port = 47615;

    public readonly FixedClock Clock = new(new DateTimeOffset(2026, 10, 27, 9, 0, 0, TimeSpan.FromHours(11)));
    public readonly FakeHost Fake = new();
    public readonly BasicHost Host;
    public readonly V2Runtime Runtime;
    public readonly TestModule Module = new();
    public readonly List<string> Log = new();
    private int requestCounter, jobCounter;

    public V2Fixture(TimeSpan? handlerTimeout = null, bool withTestModule = true)
    {
        Host = new BasicHost(Fake, "9.9.9");
        var modules = AutomationModules.All().ToList();
        if (withTestModule) modules.Add(Module);
        Runtime = V2Runtime.Create(Host, modules, Clock, TimeSpan.Zero, Log.Add, () => $"r_{Interlocked.Increment(ref requestCounter):x12}",
            () => Interlocked.Increment(ref jobCounter).ToString("x32"), "c41e9a02", "9c2e", handlerTimeout);
        Runtime.Bind(() => Token, () => Port);
        Runtime.Services.MinHeartbeatSeconds = 0.01;
    }

    public Router Router => Runtime.Router;

    public ApiRequest Req(string method, string path, object? body = null, Channel channel = Channel.Token, Dictionary<string, string>? headers = null, bool auth = true)
    {
        var h = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase) { ["Host"] = $"127.0.0.1:{Port}" };
        if (auth && channel == Channel.Token) h["Authorization"] = "Bearer " + Token;
        byte[] bytes = Array.Empty<byte>();
        if (body != null)
        {
            var text = body is string s ? s : body is JsonNode n ? n.ToJsonString() : System.Text.Json.JsonSerializer.Serialize(body);
            bytes = Encoding.UTF8.GetBytes(text);
            h["Content-Type"] = "application/json; charset=utf-8";
        }
        if (headers != null) foreach (var kv in headers) h[kv.Key] = kv.Value;
        return ApiRequest.From(method, path, h, bytes, channel);
    }

    public async Task<(ApiResponse Res, JsonObject? Body)> Call(string method, string path, object? body = null, Channel channel = Channel.Token, Dictionary<string, string>? headers = null, bool auth = true)
    {
        var res = await Router.HandleAsync(Req(method, path, body, channel, headers, auth));
        return (res, res.Body.Length > 0 ? JsonNode.Parse(res.Body) as JsonObject : null);
    }

    public static string Code(JsonObject? body) => body?["error"]?["code"]?.GetValue<string>() ?? "";
}

/// <summary>Routes for tests only, shaped like the real areas will be: a list, a lookup, a destructive delete, an async job, a revisioned write, an import that escalates.</summary>
internal sealed class TestModule : IAutomationModule
{
    public string Id => "test";
    public readonly List<(string Id, string Name)> Things = new() { ("t1", "Morning setup"), ("t2", "Mornings, quiet"), ("t3", "Evening"), ("t4", "evening")};
    public TaskCompletionSource Gate = new(TaskCreationOptions.RunContinuationsAsynchronously);
    /// <summary>Set once the job's work has begun (the registry has moved it from accepted to running). A job runs on the thread pool, so a test that lists <c>state=running</c> right after the 202 must wait for this: under load it can still be accepted.</summary>
    public TaskCompletionSource Started = new(TaskCreationOptions.RunContinuationsAsynchronously);
    public int DeleteCount;

    public void Register(ModuleBuilder b)
    {
        b.Area(() => new Capability(true));
        b.Get("/v2/things", ctx => RouteResult.Ok(new JsonObject { ["items"] = new JsonArray(Things.Select(t => (JsonNode?)new JsonObject { ["id"] = t.Id, ["name"] = t.Name }).ToArray()) }));
        b.Get("/v2/things/{ref}", ctx =>
        {
            var t = ctx.Resolve(Things, ctx.Param("ref"), "thing", x => x.Id, x => x.Name);
            return RouteResult.Ok(new JsonObject { ["id"] = t.Id, ["name"] = t.Name });
        }, revisioned: true);
        b.Delete("/v2/things/{ref}", Tier.Destructive, ctx =>
        {
            var t = ctx.Resolve(Things, ctx.Param("ref"), "thing", x => x.Id, x => x.Name);
            ctx.Effects.Add($"Deletes the thing {t.Name}.");
            ctx.UndoNote = "Settings, Undo";
            var plan = new JsonObject { ["removes"] = new JsonObject { ["things"] = 1 } };
            if (ctx.DryRun) return RouteResult.Ok(plan);
            Things.Remove(t); DeleteCount++;
            return RouteResult.Ok(new JsonObject { ["deleted"] = t.Id, ["undo"] = ctx.UndoNote });
        });
        b.Post("/v2/things/{ref}/run", Tier.Guarded, ctx =>
        {
            var t = ctx.Resolve(Things, ctx.Param("ref"), "thing", x => x.Id, x => x.Name);
            var job = ctx.Jobs.Launch("thing.run", new JobTarget("thing", t.Id, t.Name), async h =>
            {
                h.Progress(1, 2, "first");
                Started.TrySetResult();
                await Task.WhenAny(Gate.Task, Task.Delay(Timeout.Infinite, h.CancelToken)).ConfigureAwait(false);
                if (h.CancelRequested) { h.MarkCancelled(); return; }
                h.Item(new JsonObject { ["item"] = new JsonObject { ["id"] = "i1", ["name"] = "Safari" }, ["outcome"] = "moved" });
                h.Item(new JsonObject { ["item"] = new JsonObject { ["id"] = "i2", ["name"] = "Figma" }, ["outcome"] = "failed", ["note"] = "Figma did not open a window.", ["errorCode"] = "timeout" });
                h.Finish();
            }, singleton: true);
            return RouteResult.Accepted(job);
        }, body: new[] { "note" }, async: true, dryRun: true);
        b.Put("/v2/things/{ref}", Tier.Guarded, ctx =>
        {
            var t = ctx.Resolve(Things, ctx.Param("ref"), "thing", x => x.Id, x => x.Name);
            var name = ctx.Body["name"]?.GetValue<string>() ?? t.Name;
            var i = Things.IndexOf(t); Things[i] = (t.Id, name);
            ctx.Revision.Bump();
            return RouteResult.Ok(new JsonObject { ["id"] = t.Id, ["name"] = name });
        }, body: new[] { "name" });
        b.Post("/v2/things:import", Tier.Guarded, ctx =>
        {
            var replace = ctx.Body["onConflict"]?.GetValue<string>() == "replace";
            if (replace) ctx.Effects.Add("Replaces 1 thing.");
            return RouteResult.Ok(new JsonObject { ["plan"] = new JsonArray(), ["summary"] = new JsonObject { ["replace"] = replace ? 1 : 0 } });
        }, body: new[] { "file", "onConflict" }, dryRun: true, escalation: ctx => ctx.Body["onConflict"]?.GetValue<string>() == "replace" ? Tier.Destructive : Tier.Guarded);
        b.Get("/v2/slow", async ctx => { await Task.Delay(2000); return RouteResult.Ok(new JsonObject()); });
        b.Get("/v2/boom", ctx => throw new InvalidOperationException("secret detail"));
        b.Get("/v2/needs-guard", ctx => { ctx.Require(Tier.Guarded); return RouteResult.Ok(new JsonObject { ["ok"] = true }); });
    }
}
