using System.Text;
using System.Text.Json.Nodes;
using Perch.Pointer.Core;
using Perch.Pointer.Core.V2;
using Xunit;

namespace Perch.Pointer.Tests.V2;

/// <summary>The extras area beyond the shared conformance cases: the stub it is without a host, the helper rules, and a few behaviours the cases do not reach. Drives the real router over a fake host.</summary>
public class ExtrasApiTests
{
    private const string Token = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";

    private const string Fixture = """
    {
      "unavailable": {},
      "keepAwake": { "status": { "on": false, "defaultMinutes": 60 }, "schedules": [
        { "days": ["monday","tuesday","wednesday","thursday","friday"], "from": "09:00", "to": "17:00", "enabled": true },
        { "days": ["saturday","sunday"], "from": "10:00", "to": "12:30", "enabled": false } ] },
      "backup": { "settings": { "path": "/test/backups", "isDefault": false, "exists": true, "automatic": true, "keep": 14, "includeMacros": false, "hasSavedPassphrase": false },
        "files": [
          { "name": "a.perch", "date": "2026-10-26T03:00:00+11:00", "size": 10, "automatic": true },
          { "name": "b.perch", "date": "2026-10-25T03:00:00+11:00", "size": 11, "automatic": false },
          { "name": "c.perch", "date": "2026-10-24T03:00:00+11:00", "size": 12, "automatic": false } ],
        "inspections": { "a.perch": { "createdAt": "2026-10-26T03:00:00+11:00", "itemCount": 1, "macros": "none", "changes": [] } },
        "restore": { "settingsChanged": true } },
      "sync": { "status": { "enabled": true, "configured": true, "state": "idle", "host": "dav.example.com" } },
      "history": { "devices": [], "snapshots": {} },
      "health": [],
      "mirror": { "cameras": [], "permission": "unknown" },
      "break": { "phase": "idle" },
      "home": { "quickActions": ["keep-awake", "mirror"], "workspaces": [] }
    }
    """;

    private sealed class Rig
    {
        public readonly FakeExtrasHost Fake;
        public readonly V2Runtime Runtime;
        private int requests;

        public Rig(string? json = null)
        {
            Fake = new FakeExtrasHost((JsonObject)JsonNode.Parse(json ?? Fixture)!);
            var modules = AutomationModules.All().Select(m => m is ExtrasModule ? new ExtrasModule(Fake) : m).ToList();
            Runtime = V2Runtime.Create(new BasicHost(new FakeHost(), "9.9.9"), modules, new FixedClock(new DateTimeOffset(2026, 10, 27, 9, 0, 0, TimeSpan.FromHours(11))), TimeSpan.Zero,
                null, () => "r_" + Interlocked.Increment(ref requests).ToString("x12"));
            Runtime.Bind(() => Token, () => 47615);
            Fake.Attach(Runtime);
        }

        public async Task<(ApiResponse Res, JsonObject? Body)> Call(string method, string path, object? body = null, Dictionary<string, string>? headers = null, Channel channel = Channel.Token)
        {
            var h = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase) { ["Host"] = "127.0.0.1:47615" };
            if (channel == Channel.Token) h["Authorization"] = "Bearer " + Token;
            var bytes = Array.Empty<byte>();
            if (body != null) { bytes = Encoding.UTF8.GetBytes(body is JsonNode n ? n.ToJsonString() : System.Text.Json.JsonSerializer.Serialize(body)); h["Content-Type"] = "application/json; charset=utf-8"; }
            if (headers != null) foreach (var kv in headers) h[kv.Key] = kv.Value;
            var res = await Runtime.Router.HandleAsync(ApiRequest.From(method, path, h, bytes, channel));
            return (res, res.Body.Length > 0 ? JsonNode.Parse(res.Body) as JsonObject : null);
        }

        public List<string> EventTypes()
        {
            using var sub = Runtime.Events.Open(1, EventFilter.All)!;
            return sub.Replay.Select(e => e.Type).ToList();
        }
    }

    [Fact]
    public async Task WithoutAHostTheAreaIsAStubWithNoRoutes()
    {
        var f = new V2Fixture();
        var (_, caps) = await f.Call("GET", "/v2/capabilities");
        Assert.False(caps!["data"]!["areas"]!["extras"]!["available"]!.GetValue<bool>());
        Assert.Null(caps["data"]!["features"]!["extras.keepAwake"]);
        foreach (var path in new[] { "/v2/keep-awake", "/v2/backups", "/v2/sync", "/v2/history", "/v2/health", "/v2/home/quick-actions", "/v2/mirror/cameras", "/v2/break" })
            Assert.Equal(404, (await f.Call("GET", path)).Res.Status);
    }

    [Fact]
    public async Task EveryRouteOfAFeatureThePlatformLacksIsUnsupported()
    {
        var json = Fixture.Replace("\"unavailable\": {}", "\"unavailable\": { \"sync\": \"Sync is not built here.\", \"history\": \"No history.\" }");
        var rig = new Rig(json);
        var (res, body) = await rig.Call("GET", "/v2/sync");
        Assert.Equal(501, res.Status);
        Assert.Equal("extras.sync", body!["error"]!["details"]!["feature"]!.GetValue<string>());
        Assert.Equal("Sync is not built here.", body["error"]!["details"]!["reason"]!.GetValue<string>());
        Assert.Equal(501, (await rig.Call("POST", "/v2/sync:now", new { })).Res.Status);
        Assert.Equal(501, (await rig.Call("GET", "/v2/history/x/y")).Res.Status);
        Assert.Equal(501, (await rig.Call("POST", "/v2/history/x", new { })).Res.Status);
        Assert.Equal(200, (await rig.Call("GET", "/v2/backups")).Res.Status);
        var (_, caps) = await rig.Call("GET", "/v2/capabilities");
        Assert.False(caps!["data"]!["features"]!["extras.history"]!["available"]!.GetValue<bool>());
        Assert.True(caps["data"]!["features"]!["extras.backup"]!["available"]!.GetValue<bool>());
    }

    [Fact]
    public async Task ARestoreDryRunNeverReachesTheHostAndAnUnconfirmedOneNeitherDoes()
    {
        var rig = new Rig();
        Assert.Equal(200, (await rig.Call("POST", "/v2/backups/a.perch/restore?dryRun=true", new { })).Res.Status);
        Assert.Equal(428, (await rig.Call("POST", "/v2/backups/a.perch/restore", new { })).Res.Status);
        Assert.Empty(rig.Fake.Restored);
        var (res, body) = await rig.Call("POST", "/v2/backups/a.perch/restore?confirm=true&wait=5", new { });
        Assert.Equal(200, res.Status);
        Assert.Equal("succeeded", body!["data"]!["state"]!.GetValue<string>());
        Assert.Equal(new[] { "a.perch" }, rig.Fake.Restored);
    }

    [Fact]
    public async Task BackupListsPageWithLimitAndCursor()
    {
        var rig = new Rig();
        var (_, first) = await rig.Call("GET", "/v2/backups?limit=2");
        Assert.Equal(new[] { "a.perch", "b.perch" }, first!["data"]!["items"]!.AsArray().Select(i => i!["id"]!.GetValue<string>()).ToArray());
        Assert.Equal("2", first["data"]!["next"]!.GetValue<string>());
        var (_, second) = await rig.Call("GET", "/v2/backups?limit=2&cursor=2");
        Assert.Equal(new[] { "c.perch" }, second!["data"]!["items"]!.AsArray().Select(i => i!["id"]!.GetValue<string>()).ToArray());
        Assert.Null(second["data"]!["next"]);
        Assert.Equal(400, (await rig.Call("GET", "/v2/backups?cursor=-1")).Res.Status);
        Assert.Equal(400, (await rig.Call("GET", "/v2/backups?limit=1001")).Res.Status);
    }

    [Fact]
    public async Task ADeletedScheduleOffersTheAppsUndoAndRenumbersTheRest()
    {
        var rig = new Rig();
        var (res, body) = await rig.Call("DELETE", "/v2/keep-awake/schedules/1");
        Assert.Equal(200, res.Status);
        Assert.Equal("Perch shows an Undo button for ten seconds.", body!["data"]!["undo"]!.GetValue<string>());
        Assert.Equal(new[] { "Deleted the schedule" }, rig.Fake.UndoMessages);
        var (_, list) = await rig.Call("GET", "/v2/keep-awake/schedules");
        var items = list!["data"]!["items"]!.AsArray();
        Assert.Single(items);
        Assert.Equal("1", items[0]!["id"]!.GetValue<string>());
        Assert.Equal("Weekends 10:00 to 12:30", items[0]!["summary"]!.GetValue<string>());
        Assert.Empty(rig.Fake.UndoMessages.Where(m => m != "Deleted the schedule"));
    }

    [Fact]
    public async Task HomeChangedIsRaisedOnceForAnEditAndNeverForNothing()
    {
        var rig = new Rig();
        Assert.Equal(200, (await rig.Call("PUT", "/v2/home/quick-actions", new { ids = new[] { "mirror", "keep-awake" } })).Res.Status);
        Assert.Equal(new[] { "home.changed" }, rig.EventTypes().Where(t => t == "home.changed").ToArray());
        await rig.Call("PUT", "/v2/home/quick-actions", new { ids = new[] { "mirror", "keep-awake" } });          // the same list: nothing changed
        await rig.Call("PUT", "/v2/home/quick-actions?dryRun=true", new { ids = Array.Empty<string>() });          // a dry run: nothing changed
        Assert.Single(rig.EventTypes().Where(t => t == "home.changed"));
        Assert.Equal(new[] { "mirror", "keep-awake" }, rig.Fake.Home);
    }

    [Fact]
    public async Task AStaleIfMatchStopsAHomeWriteBeforeItChangesAnything()
    {
        var rig = new Rig();
        var (res, body) = await rig.Call("PUT", "/v2/home/quick-actions", new { ids = new[] { "mirror" } }, new Dictionary<string, string> { ["If-Match"] = "\"c41e9a02-0\"" });
        Assert.Equal(412, res.Status);
        Assert.Equal("conflict", body!["error"]!["code"]!.GetValue<string>());
        Assert.Equal(new[] { "keep-awake", "mirror" }, rig.Fake.Home);
    }

    [Fact]
    public async Task ASecondBackupWhileOneRunsIsBusy()
    {
        var rig = new Rig();
        var held = rig.Runtime.Jobs.Begin("backup.create", null, singleton: true);
        var (res, body) = await rig.Call("POST", "/v2/backups", new { });
        Assert.Equal(409, res.Status);
        Assert.Equal("busy", body!["error"]!["code"]!.GetValue<string>());
        held.Finish();
        Assert.Equal(202, (await rig.Call("POST", "/v2/backups", new { })).Res.Status);
    }

    [Fact]
    public async Task ScheduleBodiesAreCheckedBeforeAnythingIsChanged()
    {
        var rig = new Rig();
        var before = rig.Fake.Schedules.Count;
        Assert.Equal(422, (await rig.Call("POST", "/v2/keep-awake/schedules", new { from = "09:00", to = "09:00" })).Res.Status);
        Assert.Equal(400, (await rig.Call("POST", "/v2/keep-awake/schedules", new { from = "09:00", to = "10:00", enabled = "yes" })).Res.Status);
        var (_, bad) = await rig.Call("POST", "/v2/keep-awake/schedules", new { from = 9, to = "10:00" });
        Assert.Equal("bad-time", bad!["error"]!["details"]!["problems"]![0]!["code"]!.GetValue<string>());
        Assert.Equal(before, rig.Fake.Schedules.Count);
        Assert.Equal(0, rig.Fake.Edits);
    }

    [Fact]
    public async Task DoctorCheckFiltersByIdOrPrefixAndAnUnknownIdIsNotFound()
    {
        var rig = new Rig();
        var (res, body) = await rig.Call("GET", "/v2/doctor?check=perm,config.valid");
        Assert.Equal(200, res.Status);
        Assert.Equal(new[] { "perm.accessibility", "perm.inputMonitoring", "perm.screenRecording", "config.valid" }, body!["data"]!["checks"]!.AsArray().Select(c => c!["id"]!.GetValue<string>()).ToArray());
        Assert.Equal(4, body["data"]!["summary"]!["pass"]!.GetValue<int>() + body["data"]!["summary"]!["skip"]!.GetValue<int>() + body["data"]!["summary"]!["warn"]!.GetValue<int>() + body["data"]!["summary"]!["fail"]!.GetValue<int>());
        var (res2, nope) = await rig.Call("GET", "/v2/doctor?check=perm,nope");
        Assert.Equal(404, res2.Status);
        Assert.Equal("check", nope!["error"]!["details"]!["kind"]!.GetValue<string>());
        Assert.Equal("nope", nope["error"]!["details"]!["ref"]!.GetValue<string>());
        Assert.Equal(404, (await rig.Call("GET", "/v2/doctor?check=perm.nothing")).Res.Status);
        Assert.Equal(400, (await rig.Call("GET", "/v2/doctor?checks=perm")).Res.Status);                       // the member is check
    }

    [Fact]
    public async Task ADoctorFromAHostThatCannotTellSkipsEachFactCheckAndTheLogIsUnsupported()
    {
        var rig = new Rig();                                                                                    // a BasicHost: no diagnostics facts
        var (_, body) = await rig.Call("GET", "/v2/doctor?check=token.file,engine.eventTap,device.access,display.layout,sync.reachable,backup.folder,disk.logs");
        var checks = body!["data"]!["checks"]!.AsArray();
        Assert.Equal(7, checks.Count);
        Assert.All(checks, c => { Assert.Equal("skip", c!["status"]!.GetValue<string>()); Assert.Equal("Could not tell.", c["message"]!.GetValue<string>()); });
        Assert.Equal(501, (await rig.Call("GET", "/v2/log")).Res.Status);
    }

    // ---- the helper rules

    [Theory]
    [InlineData("mon,wed,fri", "monday,wednesday,friday")]
    [InlineData("Weekdays", "monday,tuesday,wednesday,thursday,friday")]
    [InlineData("weekends", "saturday,sunday")]
    [InlineData("every-day", "monday,tuesday,wednesday,thursday,friday,saturday,sunday")]
    [InlineData("saturday, mon", "monday,saturday")]
    [InlineData("", "monday,tuesday,wednesday,thursday,friday,saturday,sunday")]
    [InlineData("weekdays,monday", "monday,tuesday,wednesday,thursday,friday")]
    public void DaysAreReadAsTheTypedFormReadsThem(string given, string expected)
    {
        var problems = new List<JsonObject>();
        Assert.Equal(expected, string.Join(",", KeepAwakeApi.ParseDays(JsonValue.Create(given), problems)));
        Assert.Empty(problems);
    }

    [Fact]
    public void ADayThatIsNotADayIsAProblemAtItsPositionAndAnOddTypeIsRefused()
    {
        var problems = new List<JsonObject>();
        KeepAwakeApi.ParseDays(new JsonArray("monday", "someday", "mo"), problems);
        Assert.Equal(new[] { "days[1]", "days[2]" }, problems.Select(p => p["path"]!.GetValue<string>()).ToArray());
        Assert.All(problems, p => Assert.Equal("not-allowed", p["code"]!.GetValue<string>()));
        Assert.Throws<ApiFailure>(() => KeepAwakeApi.ParseDays(JsonValue.Create(3), new List<JsonObject>()));
        Assert.Throws<ApiFailure>(() => KeepAwakeApi.ParseDays(new JsonArray(1), new List<JsonObject>()));
    }

    [Theory]
    [InlineData("9:00", "09:00")]
    [InlineData("09:05", "09:05")]
    [InlineData(" 23:59 ", "23:59")]
    [InlineData("24:00", null)]
    [InlineData("9:5", null)]
    [InlineData("0900", null)]
    [InlineData("-1:00", null)]
    [InlineData("", null)]
    public void ClockTimesAreHHmm(string given, string? expected) => Assert.Equal(expected, KeepAwakeApi.ClockTime(given));
}
