using System.Net;
using System.Text;
using System.Text.Json.Nodes;
using Perch.Pointer.Core;
using Perch.Pointer.Core.Cli;
using Perch.Pointer.Core.V2;
using Xunit;

namespace Perch.Pointer.Tests.V2;

/// <summary>The perch tool's phase 8 and 9 changes: <c>doctor --check</c> and <c>--fix</c>, <c>log tail</c>, the new event lines and the new commands in the table. Mirrors the Mac tool's behaviour.</summary>
public sealed class CliExtrasTests : IDisposable
{
    private readonly string dir = Path.Combine(Path.GetTempPath(), "perch-cli-extras-" + Guid.NewGuid().ToString("N"));
    public CliExtrasTests() { Directory.CreateDirectory(dir); }
    public void Dispose() { try { Directory.Delete(dir, true); } catch (Exception) { } }

    private sealed class Answers : HttpMessageHandler
    {
        private readonly Func<string, (int Status, string Body)> answer;
        public readonly List<string> Seen = new();
        public Answers(Func<string, (int, string)> answer) { this.answer = answer; }
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            var path = request.RequestUri!.PathAndQuery;
            Seen.Add(request.Method.Method + " " + path);
            var (status, body) = path == "/ping" ? (200, """{"ok":true,"version":"9.9.9","platform":"windows","apiVersion":"2.0"}""") : answer(path);
            return Task.FromResult(new HttpResponseMessage((HttpStatusCode)status) { Content = new StringContent(body, Encoding.UTF8, "application/json") });
        }
    }

    private static string Envelope(string data) => """{"ok":true,"data":""" + data + ""","meta":{"apiVersion":"2.0","platform":"windows","requestId":"r_1"}}""";

    private AutomationCliOptions Options(Func<int, bool>? alive = null, Func<string, bool>? remove = null, string? folder = null) =>
        new(folder ?? dir, ProcessAlive: alive ?? (_ => true), Interactive: () => false, StderrIsTty: () => false, ToolVersion: "9.9.9", Env: _ => null, RemoveFile: remove);

    private async Task<(int Code, string Out, string Err)> Run(AutomationCliOptions options, HttpMessageHandler? handler, params string[] args)
    {
        var o = new StringWriter(); var e = new StringWriter();
        var code = await new CliRun(o, e, options, handler, default).RunAsync(args);
        return (code, o.ToString().Replace("\r\n", "\n"), e.ToString().Replace("\r\n", "\n"));
    }

    private static string DoctorBody() => Envelope("""
        {"healthy":true,"summary":{"pass":3,"warn":0,"fail":0,"skip":1},"checks":[
          {"id":"automation.switches","status":"pass","title":"Automation switches","message":"on","origin":"server"},
          {"id":"perm.accessibility","status":"skip","title":"Accessibility","message":"Not applicable on this platform.","origin":"server"},
          {"id":"sync.reachable","status":"pass","title":"Sync server","message":"dav.example.com answered.","origin":"server"},
          {"id":"sync.state","status":"pass","title":"Sync state","message":"idle","origin":"server"}]}
        """);

    private Answers Running() => new(path => path.StartsWith("/v2/doctor") ? (200, DoctorBody()) : (404, "{}"));

    private void WriteRunningFile() => AutomationFiles.WriteDiscovery(dir, 47615, new string('a', 64), 4242, "9.9.9", "windows");

    // ---- doctor --check

    [Fact]
    public async Task DoctorCheckKeepsOnlyTheChecksNamedByIdOrByPrefixBeforeADot()
    {
        WriteRunningFile();
        var byPrefix = await Run(Options(), Running(), "doctor", "--check", "sync");
        Assert.Equal(0, byPrefix.Code);
        Assert.Contains("sync.reachable", byPrefix.Out); Assert.Contains("sync.state", byPrefix.Out);
        Assert.DoesNotContain("connect.discovery", byPrefix.Out); Assert.DoesNotContain("automation.switches", byPrefix.Out);
        Assert.EndsWith("\n2 passed, 0 warnings, 0 failed, 0 skipped\n", byPrefix.Out);

        var mixed = await Run(Options(), Running(), "doctor", "--check", "perm.accessibility, version.tool");
        Assert.Equal(0, mixed.Code);
        Assert.Contains("perm.accessibility", mixed.Out); Assert.Contains("version.tool", mixed.Out); Assert.DoesNotContain("sync.", mixed.Out);

        var json = JsonNode.Parse((await Run(Options(), Running(), "doctor", "--check", "perm", "--json")).Out)!;
        Assert.Equal(new[] { "perm.accessibility" }, json["checks"]!.AsArray().Select(c => c!["id"]!.GetValue<string>()).ToArray());
        Assert.Equal(1, json["summary"]!["skip"]!.GetValue<int>());
        Assert.Null(json["fixed"]);
    }

    [Fact]
    public async Task AnUnknownCheckIsExitTwoAndListsTheIds()
    {
        WriteRunningFile();
        var r = await Run(Options(), Running(), "doctor", "--check", "sync,nope");
        Assert.Equal(2, r.Code);
        Assert.Equal("", r.Out);
        Assert.StartsWith("perch: There is no check called \"nope\".\nhint: The checks are: connect.discovery, connect.process, connect.ping, version.api, connect.token, version.tool, automation.switches,", r.Err);
        Assert.DoesNotContain("Perch's own checks are listed only", r.Err);
        // a prefix that is only part of a word is not a prefix: sync matches sync.* but sy does not
        Assert.Equal(2, (await Run(Options(), Running(), "doctor", "--check", "sy")).Code);
    }

    [Fact]
    public async Task WhenPerchIsNotRunningTheServerChecksAreNotThereAndSaySo()
    {
        var nowhere = Path.Combine(dir, "nowhere");
        var unknown = await Run(Options(folder: nowhere), null, "doctor", "--check", "sync.reachable");
        Assert.Equal(2, unknown.Code);
        Assert.Contains("hint: The checks are: connect.discovery,", unknown.Err);
        Assert.EndsWith("Perch's own checks are listed only when Perch is running.", unknown.Err.TrimEnd());
        // only this tool's own checks asked for: it can answer, and Perch not running is no failure of those
        var ok = await Run(Options(folder: nowhere), null, "doctor", "--check", "version.tool");
        Assert.Equal(0, ok.Code);
        Assert.Contains("pass  version.tool", ok.Out);
        // a failing client check still fails
        Assert.Equal(1, (await Run(Options(folder: nowhere), null, "doctor", "--check", "connect.discovery")).Code);
        // without a filter, not running is still exit 3
        Assert.Equal(3, (await Run(Options(folder: nowhere), null, "doctor")).Code);
    }

    // ---- doctor --fix

    private (string Json, string Token) WriteStale()
    {
        AutomationFiles.WriteDiscovery(dir, 47615, new string('b', 64), 999999, "9.9.9", "windows");
        File.WriteAllText(AutomationFiles.TokenPath(dir), new string('b', 64));
        return (AutomationFiles.DiscoveryPath(dir), AutomationFiles.TokenPath(dir));
    }

    [Fact]
    public async Task FixRemovesAStaleAutomationJsonAndItsTokenFileAndSaysSoBeforeTheReport()
    {
        var (json, token) = WriteStale();
        var removed = new List<string>();
        var r = await Run(Options(alive: _ => false, remove: p => { removed.Add(p); return true; }), null, "doctor", "--fix");
        Assert.Equal(new[] { json, token }, removed);
        Assert.StartsWith($"Fixed: Removed {json}, left over from a Perch that has quit.\nFixed: Removed {token}.\nPerch doctor\n", r.Out);
        Assert.Equal(3, r.Code);                                                   // Perch is still not running
    }

    [Fact]
    public async Task FixReallyDeletesTheFilesAndTheReportThenFindsNoFile()
    {
        var (json, token) = WriteStale();
        var r = await Run(Options(alive: _ => false), null, "doctor", "--fix");
        Assert.False(File.Exists(json)); Assert.False(File.Exists(token));
        Assert.Contains("fail  connect.discovery", r.Out);
        Assert.DoesNotContain("left over from a Perch that has quit.\nfix", r.Out.Split("Fixed:").Last());
        Assert.Equal(3, r.Code);
    }

    [Fact]
    public async Task FixInJsonCarriesTheFixedListAndNothingIsRemovedWhenPerchIsRunningOrNoFixWasAsked()
    {
        var (json, token) = WriteStale();
        var j = await Run(Options(alive: _ => false), null, "doctor", "--fix", "--json");
        var report = JsonNode.Parse(j.Out)!;
        Assert.Equal(new[] { $"Removed {json}, left over from a Perch that has quit.", $"Removed {token}." }, report["fixed"]!.AsArray().Select(f => f!.GetValue<string>()).ToArray());
        Assert.False(report["healthy"]!.GetValue<bool>());

        var (json2, token2) = WriteStale();
        var plain = await Run(Options(alive: _ => false), null, "doctor");           // no --fix: nothing is touched
        Assert.True(File.Exists(json2)); Assert.True(File.Exists(token2));
        Assert.DoesNotContain("Fixed:", plain.Out);

        File.Delete(json2); File.Delete(token2);
        WriteRunningFile();
        var removed = new List<string>();
        var running = await Run(Options(remove: p => { removed.Add(p); return true; }), Running(), "doctor", "--fix");
        Assert.Empty(removed);                                                      // a Perch that is running has nothing to fix
        Assert.DoesNotContain("Fixed:", running.Out);
        Assert.True(File.Exists(AutomationFiles.DiscoveryPath(dir)));
    }

    // ---- log tail and events

    [Fact]
    public async Task LogTailPrintsOneLineEachAndTheQueryCarriesLinesAndGrep()
    {
        WriteRunningFile();
        var handler = new Answers(path => path.StartsWith("/v2/log") ? (200, Envelope("""{"path":"/p/perch.log","lines":["first line","second line"],"total":2,"redactions":0}""")) : (404, "{}"));
        var r = await Run(Options(), handler, "log", "tail", "--lines", "2", "--grep", "sync");
        Assert.Equal(0, r.Code);
        Assert.Equal("first line\nsecond line\n", r.Out);
        Assert.Contains(handler.Seen, s => s.StartsWith("GET /v2/log?") && s.Contains("lines=2") && s.Contains("grep=sync"));
        var json = await Run(Options(), handler, "log", "tail", "--json");
        Assert.Equal("first line", JsonNode.Parse(json.Out)!["lines"]![0]!.GetValue<string>());
    }

    [Fact]
    public void TheNewEventsReadAsOneLine()
    {
        string Line(string type, string data) => Render.EventLine((JsonObject)JsonNode.Parse($$"""{"id":5,"type":"{{type}}","time":"2026-10-27T09:00:01+11:00","data":{{data}}}""")!);
        Assert.Equal("09:00:01 home.changed       3 quick actions (api)", Line("home.changed", """{"ids":["a","b","c"],"revision":"r-1","source":"api"}"""));
        Assert.Equal("09:00:01 sync.changed       syncing", Line("sync.changed", """{"state":"syncing"}"""));
        Assert.Equal("09:00:01 sync.changed       idle (Up to date)", Line("sync.changed", """{"state":"idle","detail":"Up to date"}"""));
        Assert.Equal("09:00:01 backup.created     Perch 2026-10-27.perch (2100 bytes)", Line("backup.created", """{"id":"x","name":"Perch 2026-10-27.perch","size":2100,"automatic":false,"source":"ui"}"""));
    }

    // ---- the table

    [Fact]
    public void TheNewCommandsAreInTheTableAndTheEventFilterAnswersToTypes()
    {
        var table = CliTable.Default();
        foreach (var path in new[] { "keep-awake status", "keep-awake schedule add", "keep-awake schedule list", "keep-awake schedule remove", "backup list", "backup inspect", "backup now", "backup restore", "sync status", "sync now",
                                     "history list", "history snapshots", "history show", "history save", "history restore", "health list", "health show", "home list", "home set", "home reset", "mirror cameras", "break status", "log tail" })
            Assert.NotNull(table.Find(path.Split(' ')));
        var doctor = table.Find(new[] { "doctor" })!;
        Assert.Contains(doctor.Options, o => o.Name == "check"); Assert.Contains(doctor.Options, o => o.Name == "fix");
        Assert.Contains(table.Find(new[] { "events" })!.Options, o => o.Name == "filter" && o.AllNames.Contains("types"));
    }

    [Fact]
    public async Task TheOldKeepAwakeFormsStillWorkNextToTheNewSubcommands()
    {
        WriteRunningFile();
        var handler = new Answers(path => path == "/v2/command" ? (200, Envelope("""{"message":"Keep Awake on","state":"on"}""")) : path == "/v2/keep-awake"
            ? (200, Envelope("""{"on":true,"mode":"schedule","reason":"by schedule","endsAt":"2026-10-27T17:00:00+11:00","secondsLeft":28800,"defaultMinutes":null,"schedules":{"count":2,"enabled":1,"activeNow":true}}""")) : (404, "{}"));
        var old = await Run(Options(), handler, "keep-awake", "on", "--minutes", "30");
        Assert.Equal((0, "Keep Awake on\n"), (old.Code, old.Out));
        var status = await Run(Options(), handler, "keep-awake", "status");
        Assert.Equal(0, status.Code);
        Assert.Contains("schedule", status.Out);
        Assert.Contains("POST /v2/command", handler.Seen); Assert.Contains("GET /v2/keep-awake", handler.Seen);
    }
}
