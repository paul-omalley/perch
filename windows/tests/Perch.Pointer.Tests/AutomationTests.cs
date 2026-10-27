using System.Net;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json.Nodes;
using Perch.Pointer.Core;
using Perch.Pointer.Core.Cli;
using Xunit;

namespace Perch.Pointer.Tests;

/// <summary>Ports of Tests/RemapperCoreTests/AutomationTests.swift: the same cases, the same expectations.</summary>
public class AutomationTests
{
    private static AutomationInvocation Inv(string command, params (string Key, JsonNode? Value)[] args) =>
        new(command, args.ToDictionary(a => a.Key, a => a.Value));

    private static JsonNode N(double n) => JsonValue.Create(n);
    private static JsonNode S(string s) => JsonValue.Create(s);
    private static JsonNode B(bool b) => JsonValue.Create(b);

    private static AutomationInvocation? Words(params string[] args) => Automation.FromArguments(args);

    [Fact]
    public void IndependentKeyboardControlsAreDiscoverable()
    {
        foreach (var command in new[] { "key-caps.on", "key-caps.off", "key-caps.toggle", "key-sound.on", "key-sound.off", "key-sound.toggle" })
            Assert.Contains(Automation.Commands, c => c.Id == command);
        Assert.Equal("Key Caps on", Automation.Commands.First(c => c.Id == "key-caps.on").Title);
        Assert.Equal("Keyboard Sound on", Automation.Commands.First(c => c.Id == "key-sound.on").Title);
        Assert.Equal(AutomationSafety.Safe, Automation.SafetyOf("key-caps.toggle"));
        var (value, error) = Automation.CheckedSetting("keystrokes.showKeys", JsonValue.Create(true));
        Assert.Null(error);
        Assert.Equal(true, value!.GetValue<bool>());
    }

    [Fact]
    public void LinksBecomeCommands()
    {
        Assert.Equal(Inv("keep-awake.on", ("minutes", N(30))), Automation.FromUrl("perch://keep-awake/on?minutes=30"));
        Assert.Equal("focus-dim.toggle", Automation.FromUrl("perch://focus-dim/toggle")?.Command);
        var s = Automation.FromUrl("perch://setting/set?key=scroll.direction&value=natural");
        Assert.Equal("setting.set", s?.Command);
        Assert.Equal("scroll.direction", s?.String("key"));
        Assert.Equal("natural", s?.String("value"));
        Assert.Equal("5pm", Automation.FromUrl("perch://keep-awake/on?until=5pm")?.String("until"));
        Assert.Null(Automation.FromUrl("https://example.com/a"));
        Assert.Null(Automation.FromUrl("perch://keep-awake"));
        Assert.Null(Automation.FromUrl("perch://a/b/c"));
    }

    [Fact]
    public void LinksAreTypedAndDecoded()
    {
        Assert.Equal("Keynote Pro", Automation.FromUrl("perch://keep-awake/on?app=Keynote%20Pro")?.String("app"));
        Assert.Equal(Inv("mirror.on", ("flag", B(true))), Automation.FromUrl("perch://mirror/on?flag"));
        Assert.Equal("MIRROR.ON".ToLowerInvariant(), Automation.FromUrl("perch://MIRROR/On")?.Command);
    }

    [Fact]
    public void WordsBecomeCommands()
    {
        Assert.Equal(Inv("keep-awake.on", ("minutes", N(30))), Words("keep-awake", "on", "--minutes", "30"));
        Assert.Equal("5pm", Words("keep-awake", "on", "--until=5pm")?.String("until"));
        Assert.Equal("Keynote", Words("keep-awake", "on", "--app", "Keynote")?.String("app"));
        Assert.Equal("focus-dim.toggle", Words("focus-dim", "toggle", "--json")?.Command);
        Assert.Equal(Inv("setting.set", ("key", S("scroll.smooth")), ("value", B(false))), Words("set", "scroll.smooth", "off"));
        Assert.Equal("setting.get", Words("get", "scroll.direction")?.Command);
        Assert.Equal(Inv("action.run", ("id", S("snapLeft"))), Words("action", "snapLeft"));
        Assert.Equal("Morning setup", Words("macro", "Morning", "setup")?.String("id"));
        Assert.Null(Words("state"));
        Assert.Null(Words("commands"));
        Assert.Null(Words());
        Assert.Null(Words("keep-awake"));
    }

    [Fact]
    public void ValuesAreTyped()
    {
        Assert.Equal("30", Automation.Coerce("30").ToJsonString());
        Assert.Equal("0.5", Automation.Coerce("0.5").ToJsonString());
        Assert.Equal("true", Automation.Coerce("on").ToJsonString());
        Assert.Equal("false", Automation.Coerce("false").ToJsonString());
        Assert.Equal("\"natural\"", Automation.Coerce("natural").ToJsonString());
    }

    [Fact]
    public void Tiers()
    {
        Assert.Equal(AutomationSafety.Safe, Automation.SafetyOf("keep-awake.on"));
        Assert.Equal(AutomationSafety.Safe, Automation.SafetyOf("perch.pause"));
        Assert.Equal(AutomationSafety.Safe, Automation.SafetyOf("setting.set"));
        Assert.Equal(AutomationSafety.Guarded, Automation.SafetyOf("action.run"));
        Assert.Equal(AutomationSafety.Guarded, Automation.SafetyOf("macro.run"));
        Assert.Null(Automation.SafetyOf("nothing.here"));
        var action = Inv("action.run", ("id", S("snapLeft")));
        var toggle = Inv("mirror.toggle");
        Assert.False(Automation.LinkMayRun(action, allowAny: false));
        Assert.True(Automation.LinkMayRun(action, allowAny: true));
        Assert.True(Automation.LinkMayRun(toggle, allowAny: false));
        Assert.False(Automation.LinkMayRun(Inv("nothing.here"), allowAny: true));
    }

    [Fact]
    public void EveryToggleFeatureHasThreeCommands()
    {
        foreach (var f in Automation.Toggles)
            foreach (var v in new[] { "on", "off", "toggle" })
                Assert.NotNull(Automation.Info($"{f}.{v}"));
    }

    [Fact]
    public void Problems()
    {
        Assert.Null(Automation.Problem(Inv("keep-awake.on")));
        Assert.Null(Automation.Problem(Inv("keep-awake.on", ("minutes", N(30)))));
        Assert.NotNull(Automation.Problem(Inv("keep-awake.on", ("minutes", N(0)))));
        Assert.NotNull(Automation.Problem(Inv("keep-awake.on", ("minutes", N(5)), ("until", S("5pm")))));
        Assert.NotNull(Automation.Problem(Inv("keep-awake.on", ("until", S("soon")))));
        Assert.Null(Automation.Problem(Inv("keep-awake.on", ("until", S("5pm")))));
        Assert.NotNull(Automation.Problem(Inv("bogus.on")));
        Assert.NotNull(Automation.Problem(Inv("action.run")));
        Assert.NotNull(Automation.Problem(Inv("setting.set", ("key", S("scroll.direction")), ("value", S("sideways")))));
        Assert.Null(Automation.Problem(Inv("setting.set", ("key", S("scroll.direction")), ("value", S("Natural")))));
        Assert.NotNull(Automation.Problem(Inv("setting.set", ("key", S("bindings")), ("value", S("x")))));
    }

    [Fact]
    public void SettingValues()
    {
        Assert.Equal("true", Automation.CheckedSetting("scroll.smooth", S("on")).Value?.ToJsonString());
        Assert.Equal("\"traditional\"", Automation.CheckedSetting("scroll.direction", S("TRADITIONAL")).Value?.ToJsonString());
        Assert.Equal("false", Automation.CheckedSetting("scroll.smooth", N(0)).Value?.ToJsonString());       // `perch set scroll.smooth 0`
        Assert.Equal("true", Automation.CheckedSetting("scroll.smooth", N(1)).Value?.ToJsonString());
        Assert.Equal("true", Automation.CheckedSetting("keystrokes.returnBell", S("on")).Value?.ToJsonString());
        Assert.Equal("false", Automation.CheckedSetting("keystrokes.returnBell", N(0)).Value?.ToJsonString());
        Assert.Contains(Automation.Settings, x => x.Key == "keystrokes.returnBell");
        Assert.Equal("0.5", Automation.CheckedSetting("keystrokes.volume", N(0.5)).Value?.ToJsonString());
        Assert.NotNull(Automation.CheckedSetting("keystrokes.volume", N(2)).Error);
        Assert.NotNull(Automation.CheckedSetting("secret", S("x")).Error);
    }

    [Fact]
    public void StateRoundTrips()
    {
        var on = new AutomationFeature(true, "until 5:00 pm", "2026-10-23T17:00:00+11:00");
        var off = new AutomationFeature(false);
        var s = new AutomationState
        {
            Version = "1.14.0", Platform = "windows", KeepAwake = on, FocusDim = off,
            Settings = new Dictionary<string, JsonNode?> { ["scroll.direction"] = S("natural") },
        };
        var text = s.ToJson().ToJsonString();
        var back = AutomationState.FromJson(JsonNode.Parse(text)!);
        Assert.Equal(on, back.KeepAwake);
        Assert.Equal(off, back.FocusDim);
        Assert.Equal("natural", back.Settings["scroll.direction"]?.GetValue<string>());
        Assert.Contains("\"keepAwake\"", text);
        Assert.Contains("\"cursorRing\"", text);
        Assert.Contains("\"app\":\"Perch\"", text);
    }
}

/// <summary>A host that records what it was asked and answers from a small pretend Perch.</summary>
internal sealed class FakeHost : IAutomationHost
{
    public readonly List<AutomationInvocation> Ran = new();
    public bool KeepAwakeOn;

    public Task<AutomationState> SnapshotAsync() => Task.FromResult(new AutomationState
    {
        Version = "9.9.9", Platform = "windows", KeepAwake = new AutomationFeature(KeepAwakeOn, KeepAwakeOn ? "on" : null),
        Settings = new Dictionary<string, JsonNode?> { ["scroll.direction"] = JsonValue.Create("natural") },
    });

    public Task<AutomationResult> ExecuteAsync(AutomationInvocation invocation)
    {
        Ran.Add(invocation);
        switch (invocation.Command)
        {
            case "keep-awake.on": KeepAwakeOn = true; return Task.FromResult(AutomationResult.Done("Keep Awake on"));
            case "keep-awake.off": KeepAwakeOn = false; return Task.FromResult(AutomationResult.Done("Keep Awake off"));
            case "setting.get": return Task.FromResult(AutomationResult.Done("scroll.direction is natural", JsonValue.Create("natural")));
            case "action.run": return Task.FromResult(AutomationResult.Bad("No such action."));
            case "macro.run": return Task.FromResult(AutomationResult.Failed("The macro player is not ready."));
            default: return Task.FromResult(AutomationResult.Done("ok"));
        }
    }
}

public sealed class AutomationServerTests : IDisposable
{
    private readonly string dir = Path.Combine(Path.GetTempPath(), "perch-automation-" + Guid.NewGuid().ToString("N"));
    private readonly FakeHost host = new();
    private readonly AutomationServer server;
    private readonly HttpClient http = new();

    public AutomationServerTests()
    {
        server = new AutomationServer(host, dir, "9.9.9");
        Assert.True(server.Start(preferredPort: 0));
    }

    public void Dispose()
    {
        server.Dispose(); http.Dispose();
        try { Directory.Delete(dir, true); } catch (Exception) { }
    }

    private string Url(string path) => $"http://127.0.0.1:{server.Port}{path}";

    private HttpRequestMessage Req(HttpMethod m, string path, string? token = "", string? body = null)
    {
        var r = new HttpRequestMessage(m, Url(path));
        var t = token == "" ? server.Token : token;
        if (t != null) r.Headers.Authorization = new AuthenticationHeaderValue("Bearer", t);
        if (body != null) r.Content = new StringContent(body, Encoding.UTF8, "application/json");
        return r;
    }

    private async Task<(int Status, JsonNode? Body)> Do(HttpRequestMessage r)
    {
        using var resp = await http.SendAsync(r);
        var text = await resp.Content.ReadAsStringAsync();
        return ((int)resp.StatusCode, text.Length == 0 ? null : JsonNode.Parse(text));
    }

    [Fact]
    public async Task PingNeedsNoToken()
    {
        var (status, body) = await Do(Req(HttpMethod.Get, "/ping", token: null));
        Assert.Equal(200, status);
        Assert.Equal("Perch", body?["app"]?.GetValue<string>());
        Assert.Equal("9.9.9", body?["version"]?.GetValue<string>());
        Assert.Equal("windows", body?["platform"]?.GetValue<string>());
    }

    [Fact]
    public async Task EverythingElseNeedsTheToken()
    {
        foreach (var path in new[] { "/v1/state", "/v1/commands" })
        {
            Assert.Equal(401, (await Do(Req(HttpMethod.Get, path, token: null))).Status);
            Assert.Equal(401, (await Do(Req(HttpMethod.Get, path, token: "wrong"))).Status);
            Assert.Equal(200, (await Do(Req(HttpMethod.Get, path))).Status);
        }
        Assert.Equal(401, (await Do(Req(HttpMethod.Post, "/v1/command", token: null, body: "{\"command\":\"keep-awake.on\"}"))).Status);
        Assert.Empty(host.Ran);
    }

    [Fact]
    public async Task StateAndCommandList()
    {
        var (_, state) = await Do(Req(HttpMethod.Get, "/v1/state"));
        Assert.False(state?["features"]?["keepAwake"]?["on"]?.GetValue<bool>());
        Assert.Equal("natural", state?["settings"]?["scroll.direction"]?.GetValue<string>());
        var (_, list) = await Do(Req(HttpMethod.Get, "/v1/commands"));
        var commands = (list as JsonArray)!;
        Assert.Equal(Automation.Commands.Count, commands.Count);
        Assert.Contains(commands, c => c?["id"]?.GetValue<string>() == "action.run" && c["safety"]?.GetValue<string>() == "guarded");
    }

    [Fact]
    public async Task ACommandRunsAndReturnsTheNewState()
    {
        var (status, body) = await Do(Req(HttpMethod.Post, "/v1/command", body: "{\"command\":\"keep-awake.on\",\"args\":{\"minutes\":30}}"));
        Assert.Equal(200, status);
        Assert.True(body?["ok"]?.GetValue<bool>());
        Assert.Equal("Keep Awake on", body?["message"]?.GetValue<string>());
        Assert.True(body?["state"]?["features"]?["keepAwake"]?["on"]?.GetValue<bool>());
        Assert.Equal(30, host.Ran.Single().Number("minutes"));
    }

    [Fact]
    public async Task SettingGetCarriesTheValue()
    {
        var (status, body) = await Do(Req(HttpMethod.Post, "/v1/command", body: "{\"command\":\"setting.get\",\"args\":{\"key\":\"scroll.direction\"}}"));
        Assert.Equal(200, status);
        Assert.Equal("scroll.direction is natural", body?["message"]?.GetValue<string>());
        Assert.Equal("natural", body?["value"]?.GetValue<string>());
    }

    [Fact]
    public async Task GuardedCommandsRunFromTheServer()
    {
        var (status, body) = await Do(Req(HttpMethod.Post, "/v1/command", body: "{\"command\":\"action.run\",\"args\":{\"id\":\"snapLeft\"}}"));
        Assert.Equal(400, status);                                   // the fake says there is no such action
        Assert.False(body?["ok"]?.GetValue<bool>());
        Assert.Equal("No such action.", body?["error"]?.GetValue<string>());
        Assert.Single(host.Ran);                                      // it was allowed through to the host
    }

    [Fact]
    public async Task BadRequestsAreRefusedBeforeTheHost()
    {
        Assert.Equal(400, (await Do(Req(HttpMethod.Post, "/v1/command", body: "{\"command\":\"nothing.here\"}"))).Status);
        Assert.Equal(400, (await Do(Req(HttpMethod.Post, "/v1/command", body: "{\"command\":\"keep-awake.on\",\"args\":{\"until\":\"soon\"}}"))).Status);
        Assert.Equal(400, (await Do(Req(HttpMethod.Post, "/v1/command", body: "not json"))).Status);
        Assert.Equal(400, (await Do(Req(HttpMethod.Post, "/v1/command", body: "{}"))).Status);
        Assert.Equal(400, (await Do(Req(HttpMethod.Post, "/v1/command", body: "{\"command\":\"keep-awake.on\",\"args\":5}"))).Status);
        Assert.Empty(host.Ran);
    }

    [Fact]
    public async Task AFailureInsideIsA500()
    {
        var (status, body) = await Do(Req(HttpMethod.Post, "/v1/command", body: "{\"command\":\"macro.run\",\"args\":{\"id\":\"x\"}}"));
        Assert.Equal(500, status);
        Assert.Equal("The macro player is not ready.", body?["error"]?.GetValue<string>());
    }

    [Fact]
    public async Task UnknownPathsAndWrongMethods()
    {
        Assert.Equal(404, (await Do(Req(HttpMethod.Get, "/nope"))).Status);
        Assert.Equal(405, (await Do(Req(HttpMethod.Post, "/v1/state"))).Status);
        Assert.Equal(405, (await Do(Req(HttpMethod.Get, "/v1/command"))).Status);
    }

    [Fact]
    public async Task AWebPageCannotTalkToIt()
    {
        var r = Req(HttpMethod.Get, "/v1/state");
        r.Headers.Add("Origin", "https://evil.example");
        Assert.Equal(403, (await Do(r)).Status);
        var ping = Req(HttpMethod.Get, "/ping", token: null);
        ping.Headers.Add("Origin", "https://evil.example");
        Assert.Equal(403, (await Do(ping)).Status);
    }

    [Fact]
    public async Task OnlyOurOwnHostNameIsAccepted()
    {
        var r = Req(HttpMethod.Get, "/v1/state");
        r.Headers.Host = "evil.example";
        Assert.Equal(403, (await Do(r)).Status);
        var local = Req(HttpMethod.Get, "/ping", token: null);
        local.Headers.Host = $"localhost:{server.Port}";
        Assert.Equal(200, (await Do(local)).Status);
    }

    [Fact]
    public void DiscoveryFileHasThePortAndTokenAndGoesAtStop()
    {
        var d = AutomationFiles.ReadDiscovery(dir);
        Assert.NotNull(d);
        Assert.Equal(server.Port, d!.Value.Port);
        Assert.Equal(server.Token, d.Value.Token);
        Assert.Equal(Environment.ProcessId, d.Value.Pid);
        Assert.Equal(64, server.Token.Length);
        server.Stop();
        Assert.Null(AutomationFiles.ReadDiscovery(dir));
        Assert.True(File.Exists(AutomationFiles.TokenPath(dir)));      // the token itself stays for next time
    }

    [Fact]
    public void TheTokenStaysTheSameBetweenRunsUntilReplaced()
    {
        var first = server.Token;
        server.Stop();
        using var again = new AutomationServer(host, dir, "9.9.9");
        Assert.True(again.Start(preferredPort: 0));
        Assert.Equal(first, again.Token);
        var fresh = again.NewToken();
        Assert.NotEqual(first, fresh);
        Assert.Equal(fresh, AutomationFiles.ReadDiscovery(dir)!.Value.Token);
        Assert.Equal(fresh, AutomationFiles.LoadOrCreateToken(dir));
    }

    [Fact]
    public async Task AnOldTokenStopsWorkingAfterANewOne()
    {
        var old = server.Token;
        server.NewToken();
        Assert.Equal(401, (await Do(Req(HttpMethod.Get, "/v1/state", token: old))).Status);
        Assert.Equal(200, (await Do(Req(HttpMethod.Get, "/v1/state"))).Status);
    }

    [Fact]
    public void ABusyPreferredPortFallsBackToAFreeOne()
    {
        using var other = new AutomationServer(host, Path.Combine(dir, "second"), "9.9.9");
        Assert.True(other.Start(preferredPort: server.Port));
        Assert.NotEqual(server.Port, other.Port);
        Assert.True(other.Port > 0);
    }

    // ---- the perch tool, against the real server

    private AutomationCliOptions Options => new(dir, ProcessAlive: _ => true);

    private async Task<(int Code, string Out, string Err)> Cli(params string[] args)
    {
        var o = new StringWriter(); var e = new StringWriter();
        var code = await AutomationCli.RunAsync(args, o, e, Options);
        return (code, o.ToString().TrimEnd(), e.ToString().TrimEnd());
    }

    [Fact]
    public async Task CliRunsACommand()
    {
        var (code, output, _) = await Cli("keep-awake", "on", "--minutes", "30");
        Assert.Equal(AutomationCli.Ok, code);
        Assert.Equal("Keep Awake on", output);
        Assert.Equal("keep-awake.on", host.Ran.Single().Command);
        Assert.Equal(30, host.Ran.Single().Number("minutes"));
    }

    [Fact]
    public async Task CliGetPrintsTheValueAlone()
    {
        var (code, output, _) = await Cli("get", "scroll.direction");
        Assert.Equal(AutomationCli.Ok, code);
        Assert.Equal("natural", output);
    }

    [Fact]
    public async Task CliPingStateAndCommands()
    {
        var ping = await Cli("ping");
        Assert.Equal(0, ping.Code);
        Assert.StartsWith("Perch is running (", ping.Out); Assert.Contains("\"version\":\"9.9.9\"", ping.Out);
        var state = await Cli("state");
        Assert.Equal(0, state.Code);
        Assert.Contains("\"keepAwake\"", state.Out);
        var commands = await Cli("commands");
        Assert.Equal(0, commands.Code);
        Assert.Contains("keep-awake.on", commands.Out);
        var json = await Cli("ping", "--json");
        Assert.Contains("\"app\" : \"Perch\"", json.Out);
    }

    [Fact]
    public async Task CliJsonPrintsTheRawReply()
    {
        var (code, output, _) = await Cli("keep-awake", "off", "--json");
        Assert.Equal(0, code);
        Assert.True(JsonNode.Parse(output)?["ok"]?.GetValue<bool>());
    }

    [Fact]
    public async Task CliExitCodes()
    {
        Assert.Equal(AutomationCli.Ok, (await Cli()).Code);                       // bare perch prints the help (to stdout) and exits 0
        Assert.Equal(AutomationCli.Usage, (await Cli("what")).Code);
        Assert.Equal(CliExit.Validation, (await Cli("keep-awake", "on", "--minutes", "0")).Code);              // Perch says no: validation-failed
        Assert.Equal(CliExit.Validation, (await Cli("set", "scroll.direction", "sideways")).Code);
        Assert.Equal(CliExit.Validation, (await Cli("action", "snapLeft")).Code);                  // the fake refuses it: validation-failed, exit 5
        Assert.Equal(AutomationCli.Failed, (await Cli("macro", "x")).Code);                         // and fails this one: internal, exit 1
        Assert.Empty(host.Ran.Where(r => r.Command == "keep-awake.on"));
    }

    [Fact]
    public async Task CliSaysNotRunningWhenThereIsNoFileOrNoAnswer()
    {
        var empty = new AutomationCliOptions(Path.Combine(dir, "nothing-here"), ProcessAlive: _ => true);
        var e = new StringWriter();
        Assert.Equal(AutomationCli.NotRunning, await AutomationCli.RunAsync(new[] { "ping" }, new StringWriter(), e, empty));
        Assert.Contains("not running", e.ToString());
        // A file left behind by a Perch that is gone (its process is not there).
        var gone = new AutomationCliOptions(dir, ProcessAlive: _ => false);
        Assert.Equal(AutomationCli.NotRunning, await AutomationCli.RunAsync(new[] { "ping" }, new StringWriter(), new StringWriter(), gone));
        // A file whose port nothing answers on.
        var stale = Path.Combine(dir, "stale"); Directory.CreateDirectory(stale);
        AutomationFiles.WriteDiscovery(stale, 1, "a", 1, "1", "windows");
        Assert.Equal(AutomationCli.NotRunning, await AutomationCli.RunAsync(new[] { "ping" }, new StringWriter(), new StringWriter(), new AutomationCliOptions(stale, ProcessAlive: _ => true)));
    }

    [Fact]
    public async Task CliRereadsTheTokenWhenPerchRestarted()
    {
        // The tool read automation.json, then Perch made a new token before the command arrived: it reads the file again and succeeds.
        var token = server.Token;
        var stale = Path.Combine(dir, "oldtoken"); Directory.CreateDirectory(stale);
        AutomationFiles.WriteDiscovery(stale, server.Port, "0".PadLeft(64, '0'), Environment.ProcessId, "9.9.9", "windows");
        var healer = new HealingHandler(() => AutomationFiles.WriteDiscovery(stale, server.Port, token, Environment.ProcessId, "9.9.9", "windows"));
        var o = new StringWriter();
        var code = await AutomationCli.RunAsync(new[] { "keep-awake", "on" }, o, new StringWriter(), new AutomationCliOptions(stale, ProcessAlive: _ => true), healer);
        Assert.Equal(AutomationCli.Ok, code);
    }

    [Fact]
    public async Task CliNotAuthorisedWhenTheTokenIsWrongForGood()
    {
        var wrong = Path.Combine(dir, "wrongtoken"); Directory.CreateDirectory(wrong);
        AutomationFiles.WriteDiscovery(wrong, server.Port, "f".PadLeft(64, 'f'), Environment.ProcessId, "9.9.9", "windows");
        var code = await AutomationCli.RunAsync(new[] { "state" }, new StringWriter(), new StringWriter(), new AutomationCliOptions(wrong, ProcessAlive: _ => true));
        Assert.Equal(AutomationCli.NotAuthorised, code);
    }

    [Fact]
    public async Task CliLaunchStartsPerchAndWaits()
    {
        var elsewhere = Path.Combine(dir, "launchme");
        var launched = false;
        var options = new AutomationCliOptions(elsewhere, Launch: () =>
        {
            launched = true;
            Directory.CreateDirectory(elsewhere);
            AutomationFiles.WriteDiscovery(elsewhere, server.Port, server.Token, Environment.ProcessId, "9.9.9", "windows");
            return true;
        }, LaunchWait: TimeSpan.FromSeconds(5), ProcessAlive: _ => true);
        var o = new StringWriter();
        var code = await AutomationCli.RunAsync(new[] { "keep-awake", "on", "--launch" }, o, new StringWriter(), options);
        Assert.True(launched);
        Assert.Equal(0, code);
    }

    /// <summary>Runs something just before the first request is sent (here: Perch "restarting" with a new token).</summary>
    private sealed class HealingHandler : DelegatingHandler
    {
        private readonly Action heal; private int calls;
        public HealingHandler(Action heal) : base(new HttpClientHandler()) => this.heal = heal;
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            // The first call is the /ping that finds Perch; the retry after a 401 must see the repaired file.
            if (request.RequestUri!.AbsolutePath == "/v2/command" && Interlocked.Increment(ref calls) == 1) heal();
            return base.SendAsync(request, ct);
        }
    }
}

public class AutomationLinkTests
{
    private static AutomationInvocation Inv(string c) => new(c);

    [Fact]
    public async Task SafeLinksRunByDefault()
    {
        var host = new FakeHost();
        Assert.Null(await AutomationLinks.RunAsync("perch://keep-awake/on?minutes=30", new AutomationSwitches(), host));
        Assert.Equal("keep-awake.on", host.Ran.Single().Command);
    }

    [Fact]
    public async Task GuardedLinksAreRefusedUnlessAllowed()
    {
        var host = new FakeHost();
        var notice = await AutomationLinks.RunAsync("perch://macro/run?id=x", new AutomationSwitches(), host);
        Assert.NotNull(notice);
        Assert.Empty(host.Ran);
        // Allowed: it goes through to the host (the fake then fails the macro, and the notice says so).
        var allowed = await AutomationLinks.RunAsync("perch://macro/run?id=x", new AutomationSwitches(LinksRunAny: true), host);
        Assert.Equal("The macro player is not ready.", allowed);
        Assert.Single(host.Ran);
    }

    [Fact]
    public async Task SwitchesTurnLinksOff()
    {
        var host = new FakeHost();
        Assert.NotNull(await AutomationLinks.RunAsync("perch://mirror/on", new AutomationSwitches(LinksEnabled: false), host));
        Assert.NotNull(await AutomationLinks.RunAsync("perch://mirror/on", new AutomationSwitches(Enabled: false), host));
        Assert.Empty(host.Ran);
    }

    [Fact]
    public async Task NonsenseLinksGetANotice()
    {
        var host = new FakeHost();
        Assert.NotNull(await AutomationLinks.RunAsync("https://example.com", new AutomationSwitches(), host));
        Assert.NotNull(await AutomationLinks.RunAsync("perch://bogus/thing", new AutomationSwitches(), host));
        Assert.NotNull(await AutomationLinks.RunAsync("perch://keep-awake/on?until=soon", new AutomationSwitches(), host));
        Assert.Empty(host.Ran);
    }
}

/// <summary>Runs a published (trimmed, single-file) perch tool against a real server, to prove trimming did not break it. Only runs when PERCH_TRIMMED_CLI names the file.</summary>
public class TrimmedCliCheck
{
    [Fact]
    public async Task ThePublishedToolWorks()
    {
        var exe = Environment.GetEnvironmentVariable("PERCH_TRIMMED_CLI");
        if (string.IsNullOrEmpty(exe) || !File.Exists(exe)) return;
        var dir = Path.Combine(Path.GetTempPath(), "perch-trim-" + Guid.NewGuid().ToString("N"));
        using var server = new AutomationServer(new FakeHost(), dir, "9.9.9");
        Assert.True(server.Start(preferredPort: 0));
        async Task<(int Code, string Out, string Err)> Run(params string[] args)
        {
            var p = new System.Diagnostics.Process { StartInfo = { FileName = exe, RedirectStandardOutput = true, RedirectStandardError = true, UseShellExecute = false } };
            foreach (var a in args) p.StartInfo.ArgumentList.Add(a);
            p.StartInfo.Environment["PERCH_AUTOMATION_DIR"] = dir;
            p.Start();
            var o = await p.StandardOutput.ReadToEndAsync(); var e = await p.StandardError.ReadToEndAsync();
            await p.WaitForExitAsync();
            return (p.ExitCode, o.Trim(), e.Trim());
        }
        var ping = await Run("ping"); Assert.Equal(0, ping.Code); Assert.StartsWith("Perch is running (", ping.Out); Assert.Contains("\"version\":\"9.9.9\"", ping.Out);
        var on = await Run("keep-awake", "on", "--minutes", "30"); Assert.Equal(0, on.Code); Assert.Equal("Keep Awake on", on.Out);
        var get = await Run("get", "scroll.direction"); Assert.Equal(0, get.Code); Assert.Equal("natural", get.Out);
        var state = await Run("state"); Assert.Equal(0, state.Code); Assert.Contains("\"keepAwake\"", state.Out);
        var commands = await Run("commands"); Assert.Equal(0, commands.Code); Assert.Contains("macro.run", commands.Out);
        var json = await Run("keep-awake", "off", "--json"); Assert.Equal(0, json.Code); Assert.Contains("\"ok\" : true", json.Out);
        Assert.Equal(2, (await Run("nonsense")).Code);
        Assert.Equal(5, (await Run("action", "snapLeft")).Code);
        Assert.Equal(0, (await Run("job", "list")).Code);
        Assert.Contains("keep-awake", (await Run("schema")).Out);
        Assert.Equal(0, (await Run("--help")).Code);
        server.Stop();
        Assert.Equal(3, (await Run("ping")).Code);
        try { Directory.Delete(dir, true); } catch (Exception) { }
    }
}

public class AutomationLaunchPathTests
{
    private static readonly string Tool = Path.Combine(Path.GetTempPath(), "Perch", "current", "cli");
    private static readonly string App = Path.GetFullPath(Path.Combine(Tool, "..", "Perch.exe"));

    [Fact]
    public void PerchExeIsOneFolderAboveTheTool()
    {
        Assert.Equal(App, AutomationCli.FindPerchExe(Tool, null, p => p == App));
    }

    [Fact]
    public void TheProtocolCommandIsTheFallback()
    {
        var other = Path.Combine(Path.GetTempPath(), "elsewhere", "Perch.exe");
        var command = "\"" + other + "\" --link \"%1\"";
        Assert.Equal(other, AutomationCli.FindPerchExe(Tool, command, p => p == other));
        Assert.Null(AutomationCli.FindPerchExe(Tool, command, _ => false));
        Assert.Null(AutomationCli.FindPerchExe(Tool, null, _ => false));
    }

    [Fact]
    public void ItNeverLaunchesTheToolItself()
    {
        // The protocol command names the tool (perch.exe in the cli folder): nothing else exists, so there is nothing to launch.
        var self = Path.Combine(Tool, "perch.exe");
        Assert.Null(AutomationCli.FindPerchExe(Tool, "\"" + self + "\" --link \"%1\"", p => p == self));
    }

    [Fact]
    public void ReadsTheProgramOutOfARegistryCommand()
    {
        Assert.Equal(@"C:\Users\p\AppData\Local\Perch\current\Perch.exe", AutomationCli.ExeOfCommand("\"C:\\Users\\p\\AppData\\Local\\Perch\\current\\Perch.exe\" --link \"%1\""));
        Assert.Equal(@"C:\Perch\Perch.exe", AutomationCli.ExeOfCommand(@"C:\Perch\Perch.exe --link %1"));
        Assert.Null(AutomationCli.ExeOfCommand(""));
        Assert.Null(AutomationCli.ExeOfCommand(null));
        Assert.Null(AutomationCli.ExeOfCommand("\"unterminated"));
    }
}
