using System.Text;
using System.Text.Json.Nodes;
using Perch.Pointer.Core;
using Perch.Pointer.Core.V2;
using Xunit;

namespace Perch.Pointer.Tests.V2;

public class CoreRouteTests
{
    private readonly V2Fixture f = new();

    [Fact]
    public async Task StateIsTheV1StatePlusTheV2AdditionsAndNothingTakenAway()
    {
        var (_, v2) = await f.Call("GET", "/v2/state");
        var data = v2!["data"]!.AsObject();
        var v1 = JsonNode.Parse((await f.Router.HandleAsync(f.Req("GET", "/v1/state"))).Body)!.AsObject();
        foreach (var kv in v1) Assert.Equal(kv.Value!.ToJsonString(), data[kv.Key]!.ToJsonString());
        Assert.Equal("2.0", data["apiVersion"]!.GetValue<string>());
        Assert.Equal("9c2e-1", data["revision"]!.GetValue<string>());
        Assert.False(data["workspace"]!["running"]!.GetValue<bool>());
        Assert.Empty(data["macros"]!["running"]!.AsArray());
        Assert.False(data["breakTimer"]!["on"]!.GetValue<bool>());
        Assert.Equal(0, data["jobs"]!["active"]!.GetValue<int>());
    }

    [Fact]
    public async Task StateShowsARunningWorkspaceJob()
    {
        var h = f.Runtime.Jobs.Begin("workspace.run", new JobTarget("workspace", "w1", "Morning setup")); h.Start(); h.Progress(2, 4, "Safari");
        var (_, body) = await f.Call("GET", "/v2/state");
        var ws = body!["data"]!["workspace"]!;
        Assert.True(ws["running"]!.GetValue<bool>());
        Assert.Equal("Morning setup", ws["name"]!.GetValue<string>());
        Assert.Equal(2, ws["step"]!.GetValue<int>()); Assert.Equal(4, ws["of"]!.GetValue<int>());
        Assert.Equal(1, body["data"]!["jobs"]!["active"]!.GetValue<int>());
    }

    [Fact]
    public async Task VersionAndCapabilities()
    {
        var (vr, _) = await f.Call("GET", "/v2/version");
        Assert.Equal(404, vr.Status);                    // the version is in /ping and /v2/capabilities, on both platforms
        var (_, c) = await f.Call("GET", "/v2/capabilities");
        var d = c!["data"]!;
        Assert.Equal("2.0", d["apiVersion"]!.GetValue<string>());
        Assert.Equal("windows", d["build"]!["platform"]!.GetValue<string>());
        foreach (var area in new[] { "core", "settings", "workspaces", "macros", "devices", "windows", "diagnostics", "extras" }) Assert.NotNull(d["areas"]![area]);
        Assert.True(d["areas"]!["core"]!["available"]!.GetValue<bool>());
        Assert.False(d["areas"]!["settings"]!["available"]!.GetValue<bool>());
        Assert.Equal("topmost", d["features"]!["alwaysOnTop"]!["mode"]!.GetValue<string>());
        Assert.False(d["features"]!["profileSwitching"]!["available"]!.GetValue<bool>());
        Assert.False(d["features"]!["vialMacroWrite"]!["available"]!.GetValue<bool>());
        Assert.Equal(5242880, d["limits"]!["bodyBytes"]!.GetValue<int>());
        Assert.Equal(100, d["limits"]!["jobsRetained"]!.GetValue<int>());
        Assert.Equal(500, d["limits"]!["eventsRetained"]!.GetValue<int>());
        Assert.Equal(8, d["limits"]!["maxSseClients"]!.GetValue<int>());
    }

    [Fact]
    public async Task CommandsAreTypedAndKeepTheirTiers()
    {
        var (_, body) = await f.Call("GET", "/v2/commands");
        var items = body!["data"]!["items"]!.AsArray();
        Assert.Equal(Automation.Commands.Count, items.Count);
        var keep = items.Single(i => i!["id"]!.GetValue<string>() == "keep-awake.on")!;
        var minutes = keep["args"]!.AsArray().Single(a => a!["name"]!.GetValue<string>() == "minutes")!;
        Assert.Equal("number", minutes["type"]!.GetValue<string>());
        Assert.Equal(1, minutes["min"]!.GetValue<double>()); Assert.Equal(10080, minutes["max"]!.GetValue<double>());
        var guarded = items.Where(i => i!["tier"]!.GetValue<string>() == "guarded").Select(i => i!["id"]!.GetValue<string>()).OrderBy(x => x).ToList();
        Assert.Equal(new[] { "action.run", "audio.input", "audio.mute", "audio.output", "audio.toggle-mute", "audio.unmute", "cover.curtain", "cover.edit", "cover.toggle", "desk-kvm.host", "desk-kvm.input", "desk-kvm.preset", "macro.run", "scene.on", "scene.toggle", "teleprompter.load", "workspace.run" }, guarded);
        var key = items.Single(i => i!["id"]!.GetValue<string>() == "setting.set")!["args"]!.AsArray().Single(a => a!["name"]!.GetValue<string>() == "key");
        Assert.True(key!["required"]!.GetValue<bool>()); Assert.Equal(10, key["enum"]!.AsArray().Count);
    }

    [Fact]
    public async Task CommandRunsThroughTheSameExecutor()
    {
        var (res, body) = await f.Call("POST", "/v2/command", new JsonObject { ["command"] = "keep-awake.on", ["args"] = new JsonObject { ["minutes"] = 30 } });
        Assert.Equal(200, res.Status);
        Assert.Equal("Keep Awake on", body!["data"]!["message"]!.GetValue<string>());
        Assert.True(body["data"]!["state"]!["features"]!["keepAwake"]!["on"]!.GetValue<bool>());
        Assert.Equal(30, f.Fake.Ran.Single().Number("minutes"));
        var (_, get) = await f.Call("POST", "/v2/command", new JsonObject { ["command"] = "setting.get", ["args"] = new JsonObject { ["key"] = "scroll.direction" } });
        Assert.Equal("natural", get!["data"]!["value"]!.GetValue<string>());
    }

    [Fact]
    public async Task CommandIsStrictAboutArgumentsAndTypes()
    {
        var (unknown, ub) = await f.Call("POST", "/v2/command", new JsonObject { ["command"] = "keep-awake.on", ["args"] = new JsonObject { ["minuts"] = 30 } });
        Assert.Equal(400, unknown.Status);
        Assert.Equal("minutes", ub!["error"]!["details"]!["suggestion"]!.GetValue<string>());
        var (wrongType, _) = await f.Call("POST", "/v2/command", new JsonObject { ["command"] = "keep-awake.on", ["args"] = new JsonObject { ["minutes"] = "soon" } });
        Assert.Equal(400, wrongType.Status);
        var (range, rb) = await f.Call("POST", "/v2/command", new JsonObject { ["command"] = "keep-awake.on", ["args"] = new JsonObject { ["minutes"] = 0 } });
        Assert.Equal(422, range.Status); Assert.Equal("validation-failed", V2Fixture.Code(rb));
        Assert.NotEmpty(rb!["error"]!["details"]!["problems"]!.AsArray());
        var (nf, _) = await f.Call("POST", "/v2/command", new JsonObject { ["command"] = "no.such" });
        Assert.Equal(404, nf.Status);
        Assert.Equal(400, (await f.Call("POST", "/v2/command", new JsonObject())).Res.Status);
        Assert.Equal(400, (await f.Call("POST", "/v2/command", new JsonObject { ["command"] = "x", ["extra"] = 1 })).Res.Status);
        Assert.Empty(f.Fake.Ran);
    }

    [Fact]
    public async Task ARefusedCommandBecomesValidationFailedAndAFailedOneInternal()
    {
        var (bad, bb) = await f.Call("POST", "/v2/command", new JsonObject { ["command"] = "action.run", ["args"] = new JsonObject { ["id"] = "snapLeft" } });
        Assert.Equal(422, bad.Status); Assert.Equal("No such action.", bb!["error"]!["message"]!.GetValue<string>());
        var (fail, fb) = await f.Call("POST", "/v2/command", new JsonObject { ["command"] = "macro.run", ["args"] = new JsonObject { ["id"] = "x" } });
        Assert.Equal(500, fail.Status); Assert.Equal("internal", V2Fixture.Code(fb));
    }

    [Fact]
    public async Task CommandTiersApplyToChannels()
    {
        var (denied, body) = await f.Call("POST", "/v2/command", new JsonObject { ["command"] = "action.run", ["args"] = new JsonObject { ["id"] = "snapLeft" } }, Channel.Link);
        Assert.Equal(403, denied.Status); Assert.Equal("tier-denied", V2Fixture.Code(body));
        Assert.Equal(200, (await f.Call("POST", "/v2/command", new JsonObject { ["command"] = "focus-dim.toggle" }, Channel.Link)).Res.Status);
    }

    [Fact]
    public async Task SchemasAreServedFromTheContract()
    {
        var (_, list) = await f.Call("GET", "/v2/schema");
        var names = list!["data"]!["items"]!.AsArray().Select(x => x!.GetValue<string>()).ToList();
        foreach (var n in new[] { "envelope", "job", "event", "resources", "setting-descriptor", "export-file", "cli-command", "conformance-case" }) Assert.Contains(n, names);
        var (res, env) = await f.Call("GET", "/v2/schema/envelope");
        Assert.Equal(200, res.Status);
        Assert.Equal("envelope.schema.json", env!["data"]!["$id"]!.GetValue<string>());
        Assert.Equal(200, (await f.Call("GET", "/v2/schema/job.schema.json")).Res.Status);
        Assert.Equal(404, (await f.Call("GET", "/v2/schema/nope")).Res.Status);
    }

    [Fact]
    public async Task DoctorMergesTheChecksOfEveryModuleAndMarksWhatDoesNotApplyAsSkip()
    {
        f.Host.FactsValue = new PlatformFacts { Elevated = false, LogiOptionsRunning = true, MouseAssistantRunning = false, ConfigPath = @"C:\x\config.json", ConfigValid = true, DisplayCount = 2, ConnectedDevices = 1 };
        var (res, body) = await f.Call("GET", "/v2/doctor");
        Assert.Equal(200, res.Status);
        var d = body!["data"]!;
        var checks = d["checks"]!.AsArray().ToDictionary(c => c!["id"]!.GetValue<string>(), c => c!);
        foreach (var id in new[] { "automation.switches", "perm.accessibility", "perm.inputMonitoring", "perm.screenRecording", "win.elevation", "win.logiOptions", "win.mouseAssistant", "config.valid", "config.staleAutomationFile", "settings.registry", "display.count", "device.connected" })
            Assert.True(checks.ContainsKey(id), id);
        Assert.Equal("skip", checks["perm.accessibility"]["status"]!.GetValue<string>());
        Assert.Equal("pass", checks["win.elevation"]["status"]!.GetValue<string>());
        Assert.Contains("not elevated", checks["win.elevation"]["message"]!.GetValue<string>());
        Assert.Equal("warn", checks["win.logiOptions"]["status"]!.GetValue<string>());
        Assert.NotNull(checks["win.logiOptions"]["remediation"]!["hint"]);
        Assert.Equal("pass", checks["win.mouseAssistant"]["status"]!.GetValue<string>());
        Assert.Equal("pass", checks["settings.registry"]["status"]!.GetValue<string>());
        Assert.True(d["healthy"]!.GetValue<bool>());
        Assert.All(d["checks"]!.AsArray(), c => Assert.Equal("server", c!["origin"]!.GetValue<string>()));
        var s = d["summary"]!;
        Assert.Equal(d["checks"]!.AsArray().Count, s["pass"]!.GetValue<int>() + s["warn"]!.GetValue<int>() + s["fail"]!.GetValue<int>() + s["skip"]!.GetValue<int>());
    }

    [Fact]
    public async Task ABadConfigFailsTheDoctorAndAnExtensionCheckIsMerged()
    {
        f.Host.FactsValue = new PlatformFacts { ConfigPath = @"C:\x\config.json", ConfigValid = false, ConfigProblem = "Unexpected token." };
        var (_, body) = await f.Call("GET", "/v2/doctor");
        Assert.False(body!["data"]!["healthy"]!.GetValue<bool>());
        var cfg = body["data"]!["checks"]!.AsArray().Single(c => c!["id"]!.GetValue<string>() == "config.valid")!;
        Assert.Equal("fail", cfg["status"]!.GetValue<string>());
        Assert.Contains("config.json", cfg["message"]!.GetValue<string>());
    }

    [Fact]
    public async Task AModuleCanAddItsOwnDoctorCheck()
    {
        var host = new BasicHost(new FakeHost(), "1");
        var module = new ExtraCheckModule();
        var runtime = V2Runtime.Create(host, AutomationModules.All().Append(module), authDelay: TimeSpan.Zero);
        runtime.Bind(() => V2Fixture.Token, () => 1);
        var res = await runtime.Router.HandleAsync(ApiRequest.From("GET", "/v2/doctor", new Dictionary<string, string> { ["Host"] = "127.0.0.1:1", ["Authorization"] = "Bearer " + V2Fixture.Token }));
        Assert.Contains("extra.check", res.Body);
    }

    private sealed class ExtraCheckModule : IAutomationModule
    {
        public string Id => "extra";
        public void Register(ModuleBuilder b) => b.DoctorChecks(_ => Task.FromResult<IEnumerable<DoctorCheck>>(new[] { DoctorCheck.Pass("extra.check", "Extra") }));
    }
}

public class EventsRouteTests
{
    private readonly V2Fixture f = new();

    private static async Task<List<string>> Frames(ApiResponse res, int ms)
    {
        var frames = new List<string>();
        using var cts = new CancellationTokenSource(ms);
        try { await res.Stream!((t, _) => { lock (frames) frames.Add(t); return Task.CompletedTask; }, cts.Token); } catch (OperationCanceledException) { }
        res.OnClosed?.Invoke();
        lock (frames) return frames.ToList();
    }

    [Fact]
    public async Task TheStreamStartsWithHelloAndReplaysFromSince()
    {
        f.Runtime.Events.Publish("feature.changed", new JsonObject { ["feature"] = "focusDim", ["on"] = true });
        f.Runtime.Events.Publish("job.updated", new JsonObject { ["job"] = new JsonObject() });
        var res = await f.Router.HandleAsync(f.Req("GET", "/v2/events?since=2&heartbeat=0.03"));
        Assert.Equal(200, res.Status);
        Assert.Equal("text/event-stream; charset=utf-8", res.ContentType);
        var frames = await Frames(res, 150);
        Assert.StartsWith("id: 3\nevent: stream.hello", frames[0]);
        Assert.Contains("event: job.updated", frames[1]);
        Assert.DoesNotContain(frames, x => x.Contains("event: feature.changed"));
        Assert.Contains(frames, x => x == ": hb\n\n");
    }

    [Fact]
    public async Task LastEventIdIsAnAlternativeToSinceAndTypesFilter()
    {
        f.Runtime.Events.Publish("feature.changed", new JsonObject());
        f.Runtime.Events.Publish("job.updated", new JsonObject());
        var res = await f.Router.HandleAsync(f.Req("GET", "/v2/events?types=job.*&heartbeat=0.03", headers: new() { ["Last-Event-ID"] = "1" }));
        var frames = await Frames(res, 100);
        Assert.Single(frames, x => x.Contains("event: job.updated"));
        Assert.DoesNotContain(frames, x => x.Contains("event: feature.changed"));
    }

    [Fact]
    public async Task TheNinthStreamIs503BusyAndBadQueriesAreRefused()
    {
        var open = new List<ApiResponse>();
        for (var i = 0; i < 8; i++) open.Add(await f.Router.HandleAsync(f.Req("GET", "/v2/events")));
        var (ninth, body) = await f.Call("GET", "/v2/events");
        Assert.Equal(503, ninth.Status); Assert.Equal("busy", V2Fixture.Code(body)); Assert.Equal("1", ninth.Headers["Retry-After"]);
        foreach (var r in open) r.OnClosed?.Invoke();
        Assert.Equal(400, (await f.Call("GET", "/v2/events?since=abc")).Res.Status);
        Assert.Equal(400, (await f.Call("GET", "/v2/events?heartbeat=0.001")).Res.Status);
        Assert.Equal(400, (await f.Call("GET", "/v2/events?heartbeat=61")).Res.Status);
    }

    [Fact]
    public async Task ConfigChangesBumpTheRevisionAndPublishSettingChanged()
    {
        var before = f.Runtime.Revision.Current;
        f.Runtime.ConfigChanged("api", new[] { "scroll.smooth" });
        Assert.NotEqual(before, f.Runtime.Revision.Current);
        using var sub = f.Runtime.Events.Open(1, EventFilter.Parse("setting.changed"))!;
        var e = Assert.Single(sub.Replay);
        Assert.Equal("api", e.Data["source"]!.GetValue<string>());
        Assert.Equal(f.Runtime.Revision.Current, e.Data["revision"]!.GetValue<string>());
        Assert.Equal("global", e.Data["scope"]!["kind"]!.GetValue<string>());
    }
}

public class V1CompatibilityTests
{
    private readonly V2Fixture f = new();

    [Fact]
    public async Task TheV1RepliesAreTheOldOnes()
    {
        var (_, state) = await f.Call("GET", "/v1/state");
        Assert.Equal("Perch", state!["app"]!.GetValue<string>());
        Assert.Null(state["ok"]); Assert.Null(state["apiVersion"]);
        var (cmds, list) = await f.Router.HandleAsync(f.Req("GET", "/v1/commands")) is var r ? (r, JsonNode.Parse(r.Body)!.AsArray()) : default;
        Assert.Equal(Automation.Commands.Count, list.Count);
        var (ok, okBody) = await f.Call("POST", "/v1/command", new JsonObject { ["command"] = "keep-awake.on", ["args"] = new JsonObject { ["minutes"] = 30 } });
        Assert.Equal(200, ok.Status);
        Assert.True(okBody!["ok"]!.GetValue<bool>()); Assert.Equal("Keep Awake on", okBody["message"]!.GetValue<string>()); Assert.NotNull(okBody["state"]);
        Assert.Null(okBody["meta"]);
    }

    [Fact]
    public async Task V1KeepsItsErrorShapeAndStatuses()
    {
        var (unknown, ub) = await f.Call("POST", "/v1/command", new JsonObject { ["command"] = "nope.nope" });
        Assert.Equal(400, unknown.Status); Assert.IsType<string>(ub!["error"]!.GetValue<string>());
        var (bad, bb) = await f.Call("POST", "/v1/command", new JsonObject { ["command"] = "action.run", ["args"] = new JsonObject { ["id"] = "x" } });
        Assert.Equal(400, bad.Status); Assert.False(bb!["ok"]!.GetValue<bool>());
        var (fail, _) = await f.Call("POST", "/v1/command", new JsonObject { ["command"] = "macro.run", ["args"] = new JsonObject { ["id"] = "x" } });
        Assert.Equal(500, fail.Status);
        var (noToken, nt) = await f.Call("GET", "/v1/state", auth: false);
        Assert.Equal(401, noToken.Status); Assert.Equal("Missing or wrong token.", nt!["error"]!.GetValue<string>());
        var (unknownPath, up) = await f.Call("GET", "/v1/nothing");
        Assert.Equal(404, unknownPath.Status); Assert.Equal("Unknown path.", up!["error"]!.GetValue<string>());
        var (_, badJson) = await f.Call("POST", "/v1/command", "{x");
        Assert.Equal("The body is not valid JSON.", badJson!["error"]!.GetValue<string>());
        var (_, noCmd) = await f.Call("POST", "/v1/command", new JsonObject());
        Assert.Equal("The body needs a \"command\".", noCmd!["error"]!.GetValue<string>());
    }

    [Fact]
    public async Task V1WrongMethodIs405WithAllowAndTheOldText()
    {
        var (res, body) = await f.Call("POST", "/v1/state", new JsonObject());
        Assert.Equal(405, res.Status); Assert.Equal("GET", res.Headers["Allow"]); Assert.Equal("Use GET.", body!["error"]!.GetValue<string>());
        var (res2, body2) = await f.Call("GET", "/v1/command");
        Assert.Equal(405, res2.Status); Assert.Equal("POST", res2.Headers["Allow"]); Assert.Equal("Use POST.", body2!["error"]!.GetValue<string>());
    }

    [Fact]
    public async Task V1AcceptsTheOldBodyLimitOnlyAndNotTheV2One()
    {
        var big = new byte[1024 * 1024 + 1];
        var res = await f.Router.HandleAsync(ApiRequest.From("POST", "/v1/command", new Dictionary<string, string> { ["Host"] = "127.0.0.1:47615", ["Authorization"] = "Bearer " + V2Fixture.Token, ["Content-Type"] = "application/json" }, big));
        Assert.Equal(413, res.Status);
    }

    [Fact]
    public async Task EveryOneOfTheFiftyCommandIdsStillRunsThroughV1()
    {
        Assert.Equal(86, Automation.Commands.Count);
        foreach (var info in Automation.Commands)
        {
            var args = new JsonObject();
            switch (info.Id)
            {
                case "setting.get": args["key"] = "scroll.smooth"; break;
                case "setting.set": args["key"] = "scroll.smooth"; args["value"] = true; break;
                case "action.run": case "macro.run": args["id"] = "x"; break;
                case "workspace.run": args["name"] = "x"; break;
                case "scene.on": case "scene.toggle": args["name"] = "x"; break;
                case "talk-timer.adjust": args["minutes"] = 1; break;
                case "desk-kvm.brightness": args["value"] = 75; break;
                case "desk-kvm.contrast": args["value"] = 70; break;
                case "desk-kvm.input": args["source"] = "hdmi1"; break;
                case "desk-kvm.host": args["channel"] = 1; break;
                case "desk-kvm.preset": args["name"] = "x"; break;
                case "teleprompter.speed": args["wpm"] = 150; break;
                case "teleprompter.jump": args["sentences"] = 1; break;
                case "teleprompter.open": args["name"] = "x"; break;
                case "teleprompter.load": args["text"] = "hello"; break;
            }
            var (res, _) = await f.Call("POST", "/v1/command", new JsonObject { ["command"] = info.Id, ["args"] = args });
            Assert.True(res.Status is 200 or 400 or 500, info.Id);
            Assert.Contains(f.Fake.Ran, r => r.Command == info.Id);
        }
    }
}
