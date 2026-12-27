using System.Net;
using System.Text;
using System.Text.Json.Nodes;
using Perch.Pointer.Core;
using Perch.Pointer.Core.Cli;
using Perch.Pointer.Core.V2;
using Xunit;

namespace Perch.Pointer.Tests.V2;

/// <summary>The perch tool against the real server on loopback, with a pretend app and the test module's commands added to the table.</summary>
public sealed class CliEndToEndTests : IDisposable
{
    private const string ThingsJson = """
    [
     {"path":["things"],"summary":"Test things","tier":"safe","platforms":["mac","windows"]},
     {"path":["things","list"],"summary":"List things","tier":"safe","platforms":["mac","windows"],"request":{"method":"GET","route":"/v2/things"},
      "output":{"kind":"table","itemsPath":"items","columns":[{"header":"ID","path":"id"},{"header":"NAME","path":"name"}],"quietPath":"id"}},
     {"path":["things","show"],"summary":"Show a thing","tier":"safe","platforms":["mac","windows"],"request":{"method":"GET","route":"/v2/things/{ref}"},
      "positionals":[{"name":"ref","type":"ref","ref":"workspace"}],"output":{"kind":"record"}},
     {"path":["things","delete"],"summary":"Delete a thing","tier":"destructive","platforms":["mac","windows"],"request":{"method":"DELETE","route":"/v2/things/{ref}"},
      "positionals":[{"name":"ref","type":"ref","ref":"workspace"}],"dryRun":true,"output":{"kind":"message"}},
     {"path":["things","run"],"summary":"Run a thing","tier":"guarded","platforms":["mac","windows"],"async":true,"request":{"method":"POST","route":"/v2/things/{ref}/run","body":{"note":"note"}},
      "positionals":[{"name":"ref","type":"ref","ref":"workspace"}],"options":[{"name":"note","type":"string"}],"output":{"kind":"job"}},
     {"path":["things","import"],"summary":"Import things","tier":"guarded","platforms":["mac","windows"],"request":{"method":"POST","route":"/v2/things:import","bodyFromFile":"from-file"},
      "options":[{"name":"from-file","type":"path","required":true}],"output":{"kind":"raw"}}
    ]
    """;

    private readonly string dir = Path.Combine(Path.GetTempPath(), "perch-v2-cli-" + Guid.NewGuid().ToString("N"));
    private readonly FakeHost fake = new();
    private readonly TestModule module = new();
    private readonly AutomationServer server;
    private readonly CliTable table;

    public CliEndToEndTests()
    {
        var host = new BasicHost(fake, "9.9.9");
        var runtime = V2Runtime.Create(host, AutomationModules.All().Append(module), authDelay: TimeSpan.Zero);
        runtime.Services.MinHeartbeatSeconds = 0.05;
        server = new AutomationServer(fake, dir, "9.9.9", "windows", runtime);
        Assert.True(server.Start(preferredPort: 0));
        table = new CliTable(CliTable.Default().Commands.Concat(CliTable.FromJson(ThingsJson)));
    }

    public void Dispose() { server.Dispose(); try { Directory.Delete(dir, true); } catch (Exception) { } }

    private AutomationCliOptions Options(Func<bool>? interactive = null, Func<string?>? readLine = null, Func<bool>? tty = null, Func<string, string>? readFile = null) =>
        new(dir, ProcessAlive: _ => true, Interactive: interactive ?? (() => false), StderrIsTty: tty ?? (() => false), ReadLine: readLine, ToolVersion: "9.9.9", ReadFile: readFile, Env: _ => null);

    private async Task<(int Code, string Out, string Err)> Cli(params string[] args) => await Run(Options(), null, args);

    private async Task<(int Code, string Out, string Err)> Run(AutomationCliOptions options, HttpMessageHandler? handler, params string[] args)
    {
        var o = new StringWriter(); var e = new StringWriter();
        var code = await new CliRun(o, e, options, handler, default, table).RunAsync(args);
        return (code, o.ToString().TrimEnd(), e.ToString().TrimEnd());
    }

    // ---- reads

    [Fact]
    public async Task PingStateCommandsAndVersion()
    {
        Assert.StartsWith("Perch is running (", (await Cli("ping")).Out);
        Assert.Contains("\"apiVersion\":\"2.0\"", (await Cli("ping")).Out);
        Assert.Contains("\"apiVersion\" : \"2.0\"", (await Cli("ping", "--json")).Out);
        var state = await Cli("state");
        Assert.Contains("\"apiVersion\" : \"2.0\"", state.Out); Assert.Contains("\"keepAwake\"", state.Out); Assert.Contains("\n", state.Out);
        var v1 = JsonNode.Parse((await Cli("state", "--json")).Out)!.AsObject();
        Assert.Null(v1["apiVersion"]); Assert.Null(v1["revision"]); Assert.Null(v1["jobs"]);
        Assert.Equal("windows", v1["platform"]!.GetValue<string>());
        var commands = await Cli("commands");
        Assert.Contains("keep-awake.on", commands.Out); Assert.Contains("guarded", commands.Out);
        var bare = JsonNode.Parse((await Cli("commands", "--json")).Out)!.AsArray();
        Assert.Equal(77, bare.Count); Assert.NotNull(bare[0]!["safety"]);
        Assert.Equal("perch 9.9.9 (api 2.0), Perch 9.9.9 on windows", (await Cli("version")).Out);
        Assert.Equal("perch 9.9.9 (api 2.0), Perch 9.9.9 on windows", (await Cli("--version")).Out);
        var vj = JsonNode.Parse((await Cli("version", "--json")).Out)!;
        Assert.Equal("2.0", vj["tool"]!["apiVersion"]!.GetValue<string>()); Assert.Equal("windows", vj["app"]!["platform"]!.GetValue<string>());
    }

    [Fact]
    public async Task CapabilitiesAndDoctor()
    {
        var caps = await Cli("capabilities");
        Assert.Equal(0, caps.Code); Assert.Contains("Areas:", caps.Out); Assert.Contains("profileSwitching", caps.Out); Assert.Contains("not available", caps.Out);
        var capsJson = JsonNode.Parse((await Cli("capabilities", "--json")).Out)!;
        Assert.Equal("windows", capsJson["build"]!["platform"]!.GetValue<string>());
        var doctor = await Cli("doctor");
        Assert.Equal(0, doctor.Code);
        Assert.Contains("Perch doctor", doctor.Out); Assert.Contains("pass  connect.discovery", doctor.Out); Assert.Contains("connect.token", doctor.Out); Assert.Contains("config.valid", doctor.Out); Assert.Matches(@"\n\n\d+ passed, \d+ warnings, 0 failed, \d+ skipped$", doctor.Out);
        var dj = JsonNode.Parse((await Cli("doctor", "--json")).Out)!;
        var ids = dj["checks"]!.AsArray().Select(c => c!["id"]!.GetValue<string>()).ToList();
        foreach (var id in new[] { "connect.discovery", "connect.process", "connect.ping", "connect.token", "version.api", "version.tool", "automation.switches", "win.elevation" }) Assert.Contains(id, ids);
        Assert.Equal("cli", dj["checks"]!.AsArray().First(c => c!["id"]!.GetValue<string>() == "connect.ping")!["origin"]!.GetValue<string>());
        Assert.Equal("server", dj["checks"]!.AsArray().First(c => c!["id"]!.GetValue<string>() == "automation.switches")!["origin"]!.GetValue<string>());
    }

    [Fact]
    public async Task DoctorStillPrintsTheClientChecksWhenPerchIsNotRunning()
    {
        var o = new StringWriter();
        var code = await new CliRun(o, new StringWriter(), new AutomationCliOptions(Path.Combine(dir, "nowhere"), ProcessAlive: _ => true, ToolVersion: "9.9.9"), null, default, table).RunAsync(new[] { "doctor" });
        Assert.Equal(3, code);
        Assert.Contains("fail  connect.discovery", o.ToString()); Assert.Contains("fix: Start Perch", o.ToString());
        // a stale file: process gone
        var stale = new StringWriter();
        var staleCode = await new CliRun(stale, new StringWriter(), new AutomationCliOptions(dir, ProcessAlive: _ => false, ToolVersion: "9.9.9"), null, default, table).RunAsync(new[] { "doctor", "--json" });
        Assert.Equal(3, staleCode);
        Assert.Contains("left over from a Perch that has quit", stale.ToString());
    }

    // ---- the old forms

    [Fact]
    public async Task OldFormsKeepTheirOutputAndTheirJsonShape()
    {
        var run = await Cli("keep-awake", "on", "--minutes", "30");
        Assert.Equal((0, "Keep Awake on"), (run.Code, run.Out));
        Assert.Equal(30, fake.Ran.Last().Number("minutes"));
        var j = JsonNode.Parse((await Cli("keep-awake", "off", "--json")).Out)!.AsObject();
        Assert.Equal(new[] { "message", "ok", "state" }, j.Select(kv => kv.Key).ToArray());      // the v1 shape (keys sorted, as the Mac tool prints them), no envelope
        Assert.True(j["ok"]!.GetValue<bool>()); Assert.Null(j["meta"]);
        var got = await Cli("get", "scroll.direction");
        Assert.Equal("natural", got.Out);
        var withValue = JsonNode.Parse((await Cli("get", "scroll.direction", "--json")).Out)!;
        Assert.Equal("natural", withValue["value"]!.GetValue<string>());
        Assert.Equal("Keep Awake on", (await Cli("--quiet", "keep-awake", "on")).Out == "" ? "Keep Awake on" : "loud");
    }

    [Fact]
    public async Task OldFormsMapRefusalsToTheExitTableAndAddACodeToTheirJsonError()
    {
        var refused = await Cli("action", "snapLeft", "--json");
        Assert.Equal(5, refused.Code);
        var err = JsonNode.Parse(refused.Out)!.AsObject();
        Assert.Equal(new[] { "code", "error", "ok" }, err.Select(kv => kv.Key).ToArray());
        Assert.False(err["ok"]!.GetValue<bool>()); Assert.Equal("No such action.", err["error"]!.GetValue<string>()); Assert.Equal("validation-failed", err["code"]!.GetValue<string>());
        var text = await Cli("action", "snapLeft");
        Assert.Equal(5, text.Code); Assert.Equal("perch: No such action.", text.Err);
        var failed = await Cli("macro", "x");
        Assert.Equal(1, failed.Code);
    }

    [Fact]
    public async Task AnotherV2FlagTurnsTheOldJsonIntoTheEnvelope()
    {
        var env = JsonNode.Parse((await Cli("keep-awake", "off", "--envelope")).Out)!;
        Assert.True(env["ok"]!.GetValue<bool>()); Assert.Equal("2.0", env["meta"]!["apiVersion"]!.GetValue<string>());
        var withWait = JsonNode.Parse((await Cli("keep-awake", "off", "--json", "--wait")).Out)!;
        Assert.Null(withWait["ok"]);                                 // plain data, not the v1 shape
        Assert.NotNull(withWait["message"]);
        var badEnv = JsonNode.Parse((await Cli("action", "x", "--envelope")).Out)!;
        Assert.False(badEnv["ok"]!.GetValue<bool>()); Assert.Equal("validation-failed", badEnv["error"]!["code"]!.GetValue<string>());
    }

    [Fact]
    public async Task ATypoOnAnOldFormWarnsOnStderrAndStillRuns()
    {
        var r = await Cli("keep-awake", "on", "--minuts", "30");
        Assert.Equal(0, r.Code);
        Assert.Contains("warning: unknown option --minuts (did you mean --minutes?)", r.Err);
        Assert.False(fake.Ran.Last().Has("minuts"));
    }

    // ---- errors and exit codes

    [Fact]
    public async Task ExitCodesFollowTheErrorTable()
    {
        Assert.Equal(8, (await Cli("job", "show", "j_nope")).Code);
        var nf = await Cli("job", "show", "j_nope");
        Assert.Contains("perch: There is no job called \"j_nope\".", nf.Err);
        Assert.Equal(8, (await Cli("things", "show", "quiet")).Code);
        var amb = await Cli("things", "show", "Mor");
        Assert.Equal(12, amb.Code); Assert.Contains("hint: Use the id, or more of the name.", amb.Err); Assert.Contains("  t1  Morning setup", amb.Err); Assert.Contains("  t2  Mornings, quiet", amb.Err);
        Assert.Equal(0, (await Cli("things", "show", "quiet", "--fuzzy")).Code);
        Assert.Equal(8, (await Cli("things", "show", "Morning", "--exact")).Code);
        var json = await Cli("things", "show", "quiet", "--json");
        Assert.Equal(8, json.Code); Assert.Equal("not-found", JsonNode.Parse(json.Out)!["code"]!.GetValue<string>()); Assert.Equal("", json.Err);
        var envelope = await Cli("things", "show", "quiet", "--envelope");
        Assert.Equal(8, envelope.Code); Assert.False(JsonNode.Parse(envelope.Out)!["ok"]!.GetValue<bool>());
    }

    [Fact]
    public async Task ForbiddenAndBadTokenCases()
    {
        var wrong = Path.Combine(dir, "wrong"); Directory.CreateDirectory(wrong);
        AutomationFiles.WriteDiscovery(wrong, server.Port, new string('f', 64), Environment.ProcessId, "9.9.9", "windows");
        var o = new StringWriter(); var e = new StringWriter();
        var code = await new CliRun(o, e, new AutomationCliOptions(wrong, ProcessAlive: _ => true), null, default, table).RunAsync(new[] { "job", "list" });
        Assert.Equal(4, code); Assert.Contains("refused the token", e.ToString());
    }

    // ---- tables, records and quiet

    [Fact]
    public async Task ListsPrintATableAndQuietPrintsIds()
    {
        var list = await Cli("things", "list");
        Assert.Equal("ID NAME", list.Out.Split('\n')[0].TrimEnd());
        Assert.Contains("t1 Morning setup", list.Out);
        Assert.Equal("t1\nt2\nt3\nt4", (await Cli("things", "list", "--quiet")).Out.Replace("\r", ""));
        var show = await Cli("things", "show", "t3");
        Assert.Contains("id:", show.Out); Assert.Contains("name:", show.Out);
        var json = JsonNode.Parse((await Cli("things", "list", "--json")).Out)!;
        Assert.Equal(4, json["items"]!.AsArray().Count);
    }

    // ---- destructive

    [Fact]
    public async Task DestructiveWithoutYesPrintsWhatWouldHappenAndExits13()
    {
        var r = await Cli("things", "delete", "t3");
        Assert.Equal(13, r.Code); Assert.Contains("Deletes the thing Evening.", r.Err);
        Assert.Equal(0, module.DeleteCount);
    }

    [Fact]
    public async Task YesConfirmsAndAPromptAsksWhenAPersonIsThere()
    {
        Assert.Equal(0, (await Cli("things", "delete", "t3", "--yes")).Code);
        Assert.Equal(1, module.DeleteCount);
        var asked = new List<string>();
        var no = await Run(Options(interactive: () => true, readLine: () => "n"), null, "things", "delete", "t1");
        Assert.Equal(13, no.Code); Assert.Contains("Continue? [y/N]", no.Err); Assert.Equal(1, module.DeleteCount);
        var yes = await Run(Options(interactive: () => true, readLine: () => "y"), null, "things", "delete", "t1");
        Assert.Equal(0, yes.Code); Assert.Equal(2, module.DeleteCount);
        var dry = await Cli("things", "delete", "t2", "--dry-run");
        Assert.Equal(0, dry.Code); Assert.Equal(2, module.DeleteCount);
    }

    // ---- jobs

    [Fact]
    public async Task ACommandThatStartsAJobPrintsItsIdAndExitsZero()
    {
        var r = await Cli("things", "run", "t3");
        Assert.Equal(0, r.Code);
        Assert.Matches(@"^Accepted job j_[0-9a-f]{32} \(thing\.run: Evening\)$", r.Out);
        var id = r.Out.Split(' ')[2];
        Assert.Contains(id, (await Cli("job", "list")).Out);
        Assert.Equal(id, (await Cli("job", "list", "--quiet")).Out);
        var shown = await Cli("job", "show", id);
        Assert.True(System.Text.RegularExpressions.Regex.IsMatch(shown.Out, "accepted|running"), shown.Code + "|" + shown.Out + "|" + shown.Err);
        var cancel = await Cli("job", "cancel", id);
        Assert.Equal(0, cancel.Code);
        var waited = await Cli("job", "wait", id, "--timeout", "10s");
        Assert.Equal(11, waited.Code);
        Assert.Contains("cancelled", waited.Out);
    }

    [Fact]
    public async Task WaitFollowsTheJobAndExitsByItsOutcome()
    {
        var call = Cli("things", "run", "t3", "--wait");
        await Task.Delay(150);
        Assert.False(call.IsCompleted);
        module.Gate.SetResult();
        var r = await call;
        Assert.Equal(1, r.Code);                                     // partial: Figma failed
        Assert.Contains("succeeded (partial)", r.Out); Assert.Contains("moved", r.Out); Assert.Contains("failed", r.Out); Assert.Contains("Figma did not open a window.", r.Out);
    }

    [Fact]
    public async Task WaitThatRunsOutExits9AndTheJobKeepsGoing()
    {
        var r = await Cli("things", "run", "t3", "--wait", "--timeout", "300ms");
        Assert.Equal(9, r.Code);
        Assert.Contains("still running", r.Err);
        var id = server.Runtime.Jobs.List()[0]["jobId"]!.GetValue<string>();
        Assert.Contains(id, r.Err.Replace("perch job wait ", ""));
        Assert.Equal("running", server.Runtime.Jobs.Get(id)!["state"]!.GetValue<string>());
        module.Gate.SetResult();
    }

    [Fact]
    public async Task ASecondRunOfASingletonJobIsBusyExit10()
    {
        await Cli("things", "run", "t3");
        var again = await Cli("things", "run", "t1");
        Assert.Equal(10, again.Code); Assert.Contains("already running", again.Err);
        module.Gate.SetResult();
    }

    [Fact]
    public async Task ProgressGoesToStderrOnlyForATerminal()
    {
        var call = Run(Options(tty: () => true), null, "things", "run", "t3", "--wait");
        await Task.Delay(150);
        module.Gate.SetResult();
        var r = await call;
        Assert.Contains("step 1 of 2: first", r.Err);
        var quiet = Run(Options(tty: () => true), null, "things", "run", "t1", "--wait", "--quiet");
        await Task.Delay(100);
        var q = await quiet;
        Assert.DoesNotContain("step 1", q.Err); Assert.StartsWith("Job ", q.Out);          // quiet silences the progress, not the result
    }

    [Fact]
    public async Task ImportsReadAFileForTheBody()
    {
        var r = await Run(Options(readFile: _ => "{\"onConflict\":\"skip\"}"), null, "things", "import", "--from-file", "x.json");
        Assert.Equal(0, r.Code); Assert.Contains("\"summary\"", r.Out);
        var denied = await Run(Options(readFile: _ => "{\"onConflict\":\"replace\"}"), null, "things", "import", "--from-file", "x.json");
        Assert.Equal(13, denied.Code);
    }

    // ---- events

    [Fact]
    public async Task EventsPrintOneLinePerEventAndStopAtCount()
    {
        var run = Cli("events", "--count", "2", "--timeout", "10s");
        await Task.Delay(300);
        server.Runtime.Events.Publish("feature.changed", new JsonObject { ["feature"] = "focusDim", ["on"] = true });
        server.Runtime.Events.Publish("device.connected", new JsonObject { ["device"] = new JsonObject { ["id"] = "mxMaster3S" } });
        var r = await run;
        Assert.Equal(0, r.Code);
        var lines = r.Out.Split('\n');
        Assert.Equal(2, lines.Length);
        Assert.Contains("feature.changed", lines[0]); Assert.Contains("focusDim on", lines[0]); Assert.Contains("device.connected", lines[1]);
    }

    [Fact]
    public async Task EventsFilterReplayAndJson()
    {
        server.Runtime.Events.Publish("feature.changed", new JsonObject { ["feature"] = "mirror", ["on"] = true });
        server.Runtime.Events.Publish("job.updated", new JsonObject { ["job"] = new JsonObject { ["jobId"] = "j_x", ["kind"] = "k", ["state"] = "running" } });
        var r = await Cli("events", "--since", "1", "--filter", "job.*", "--json", "--count", "1", "--timeout", "10s");
        Assert.Equal(0, r.Code);
        var lines = r.Out.Split('\n').Select(l => JsonNode.Parse(l)!).ToList();
        Assert.Single(lines);                                                         // the hello is protocol, not an event: it is not printed
        Assert.Equal("job.updated", lines.Last()["type"]!.GetValue<string>());
        Assert.StartsWith("{\"data\":{\"job\":", r.Out);                              // keys sorted, as the Mac tool prints them
        Assert.DoesNotContain(lines, l => l["type"]!.GetValue<string>() == "feature.changed");
    }

    [Fact]
    public async Task EventsEndAtTheTimeoutWithExitZero()
    {
        var sw = System.Diagnostics.Stopwatch.StartNew();
        var r = await Cli("events", "--timeout", "400ms");
        Assert.Equal(0, r.Code);
        Assert.InRange(sw.ElapsedMilliseconds, 300, 3000);
    }

    // ---- connection flags and versions

    [Fact]
    public async Task HostFileAndPortFlags()
    {
        var elsewhere = Path.Combine(dir, "else"); Directory.CreateDirectory(elsewhere);
        var file = Path.Combine(elsewhere, "automation.json");
        AutomationFiles.WriteDiscovery(elsewhere, 1, server.Token, Environment.ProcessId, "9.9.9", "windows");        // the wrong port in the file
        var o = new AutomationCliOptions(Path.Combine(dir, "nowhere"), ProcessAlive: _ => true, ToolVersion: "9.9.9");
        var viaFile = await Run(o, null, "ping", "--host-file", file, "--port", server.Port.ToString());
        Assert.Equal(0, viaFile.Code); Assert.StartsWith("Perch is running (", viaFile.Out);
        Assert.Equal(3, (await Run(o, null, "ping", "--host-file", file)).Code);
    }

    private sealed class Canned : HttpMessageHandler
    {
        private readonly string ping; public readonly List<string> Seen = new();
        public Canned(string ping) { this.ping = ping; }
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            Seen.Add(request.Method + " " + request.RequestUri!.AbsolutePath);
            var path = request.RequestUri.AbsolutePath;
            var body = path == "/ping" ? ping : path == "/v1/command" ? "{\"ok\":true,\"message\":\"Keep Awake on\"}"
                : path == "/v2/command" ? "{\"ok\":true,\"data\":{\"message\":\"Keep Awake on\"},\"meta\":{\"apiVersion\":\"2.7\",\"platform\":\"windows\",\"requestId\":\"r_1\"}}" : "{\"ok\":false,\"error\":\"Unknown path.\"}";
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent(body, Encoding.UTF8, "application/json") });
        }
    }

    [Fact]
    public async Task BadValuesOnTheOldFormsAreRefusedByPerchWithExitFive()
    {
        Assert.Equal(5, (await Cli("keep-awake", "on", "--minutes", "0")).Code);
        Assert.Equal(5, (await Cli("set", "scroll.direction", "sideways")).Code);
        var r = await Cli("break", "start", "--minutes", "900");
        Assert.Equal(5, r.Code); Assert.Contains("from 1 to 180", r.Err);
    }

    [Fact]
    public async Task AnOldPerchSpeaksOnlyTheOldForms()
    {
        var old = new Canned("{\"app\":\"Perch\",\"version\":\"1.0.0\",\"platform\":\"windows\"}");
        var legacy = await Run(Options(), old, "keep-awake", "on");
        Assert.Equal((0, "Keep Awake on"), (legacy.Code, legacy.Out));
        Assert.Contains("POST /v1/command", old.Seen);
        var modern = await Run(Options(), old, "job", "list");
        Assert.Equal(7, modern.Code); Assert.Contains("older than the perch tool.\nhint: Update Perch.", modern.Err.Replace("\r\n", "\n"));
        Assert.Contains("older than the perch tool", (await Run(Options(), old, "doctor")).Out);
    }

    [Fact]
    public async Task ANewerApiMajorTellsYouToUpdateTheTool()
    {
        var future = new Canned("{\"app\":\"Perch\",\"version\":\"9.0.0\",\"platform\":\"windows\",\"apiVersion\":\"3.1\"}");
        var r = await Run(Options(), future, "keep-awake", "on");
        Assert.Equal(7, r.Code); Assert.Contains("Update the perch tool.", r.Err);
        var minor = new Canned("{\"app\":\"Perch\",\"version\":\"9.0.0\",\"platform\":\"windows\",\"apiVersion\":\"2.7\"}");
        Assert.Equal(0, (await Run(Options(), minor, "keep-awake", "on")).Code);
    }
}
