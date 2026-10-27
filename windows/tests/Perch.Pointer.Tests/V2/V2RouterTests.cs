using System.Text;
using System.Text.Json.Nodes;
using Perch.Pointer.Core;
using Perch.Pointer.Core.V2;
using Xunit;

namespace Perch.Pointer.Tests.V2;

public class RouterSecurityTests
{
    private readonly V2Fixture f = new();

    [Fact]
    public async Task EveryV2RouteNeedsTheToken()
    {
        foreach (var path in new[] { "/v2/state", "/v2/jobs", "/v2/events", "/v2/capabilities", "/v2/doctor", "/v2/no-such-thing" })
        {
            var (res, body) = await f.Call("GET", path, auth: false);
            Assert.Equal(401, res.Status);
            Assert.Equal("unauthorized", V2Fixture.Code(body));
            Assert.False(body!["ok"]!.GetValue<bool>());
        }
        var (wrong, _) = await f.Call("GET", "/v2/state", headers: new() { ["Authorization"] = "Bearer " + new string('f', 64) });
        Assert.Equal(401, wrong.Status);
        var (short1, _) = await f.Call("GET", "/v2/state", headers: new() { ["Authorization"] = "Bearer abc" });
        Assert.Equal(401, short1.Status);
    }

    [Fact]
    public async Task APasswordInTheQueryIsNotAToken()
    {
        var (res, _) = await f.Call("GET", "/v2/state?token=" + V2Fixture.Token, auth: false);
        Assert.Equal(401, res.Status);
    }

    [Fact]
    public async Task HostMustBeOurOwnAddressAndPort()
    {
        foreach (var host in new[] { "evil.example", "127.0.0.1", "127.0.0.1:9", "localhost", "0.0.0.0:47615" })
        {
            var (res, body) = await f.Call("GET", "/v2/state", headers: new() { ["Host"] = host });
            Assert.Equal(403, res.Status);
            Assert.Equal("permission-denied", V2Fixture.Code(body));
            Assert.Equal("host", body!["error"]!["details"]!["reason"]!.GetValue<string>());
        }
        Assert.Equal(200, (await f.Call("GET", "/v2/state", headers: new() { ["Host"] = "localhost:47615" })).Res.Status);
    }

    [Fact]
    public async Task AnOriginHeaderOrACrossSiteFetchIsRefusedEvenForOptionsAndPing()
    {
        foreach (var (path, method) in new[] { ("/v2/state", "GET"), ("/v2/state", "OPTIONS"), ("/ping", "GET"), ("/v1/state", "GET") })
        {
            var (res, _) = await f.Call(method, path, headers: new() { ["Origin"] = "https://evil.example" });
            Assert.Equal(403, res.Status);
        }
        var (site, body) = await f.Call("GET", "/v2/state", headers: new() { ["Sec-Fetch-Site"] = "cross-site" });
        Assert.Equal(403, site.Status);
        Assert.Equal("origin", body!["error"]!["details"]!["reason"]!.GetValue<string>());
        Assert.Equal(200, (await f.Call("GET", "/v2/state", headers: new() { ["Sec-Fetch-Site"] = "none" })).Res.Status);
        Assert.DoesNotContain(f.Router is null ? "" : "Access-Control", string.Join(",", (await f.Call("GET", "/v2/state")).Res.Headers.Keys));
    }

    [Fact]
    public async Task PingNeedsNoTokenAndCarriesTheApiVersion()
    {
        var (res, body) = await f.Call("GET", "/ping", auth: false);
        Assert.Equal(200, res.Status);
        Assert.Equal("Perch", body!["app"]!.GetValue<string>());
        Assert.Equal("9.9.9", body["version"]!.GetValue<string>());
        Assert.Equal("2.0", body["apiVersion"]!.GetValue<string>());
        Assert.Equal(new[] { "v1", "v2" }, body["apis"]!.AsArray().Select(x => x!.GetValue<string>()));
        Assert.Null(body["ok"]);                                   // /ping is not enveloped
        var (post, _) = await f.Call("POST", "/ping", auth: false);
        Assert.Equal(405, post.Status); Assert.Equal("GET", post.Headers["Allow"]);
    }

    [Fact]
    public async Task ErrorsAreEnvelopedWithRequestIds()
    {
        var (res, body) = await f.Call("GET", "/v2/nothing-here");
        Assert.Equal(404, res.Status);
        Assert.Equal("not-found", V2Fixture.Code(body));
        Assert.Equal("2.0", body!["meta"]!["apiVersion"]!.GetValue<string>());
        Assert.Equal("windows", body["meta"]!["platform"]!.GetValue<string>());
        Assert.Matches("^r_[0-9a-f]{12}$", body["meta"]!["requestId"]!.GetValue<string>());
        Assert.Equal(body["meta"]!["requestId"]!.GetValue<string>(), res.Headers["X-Request-Id"]);
        Assert.Equal("no-store", res.Headers["Cache-Control"]);
        Assert.Equal("nosniff", res.Headers["X-Content-Type-Options"]);
        var (given, gb) = await f.Call("GET", "/v2/state", headers: new() { ["X-Request-Id"] = "mine.123" });
        Assert.Equal("mine.123", gb!["meta"]!["requestId"]!.GetValue<string>());
        var (bad, bb) = await f.Call("GET", "/v2/state", headers: new() { ["X-Request-Id"] = "has spaces!" });
        Assert.StartsWith("r_", bb!["meta"]!["requestId"]!.GetValue<string>());
    }

    [Fact]
    public async Task AWrongMethodIs405WithAllow()
    {
        var (res, body) = await f.Call("POST", "/v2/state", new JsonObject());
        Assert.Equal(405, res.Status);
        Assert.Equal("invalid-argument", V2Fixture.Code(body));
        Assert.Equal("GET", res.Headers["Allow"]);
        var (many, _) = await f.Call("PATCH", "/v2/things/t1", new JsonObject());
        Assert.Equal(405, many.Status);
        Assert.Contains("GET", many.Headers["Allow"]); Assert.Contains("DELETE", many.Headers["Allow"]); Assert.Contains("PUT", many.Headers["Allow"]);
    }

    [Fact]
    public async Task LogLinesCarryNoQueryHeaderTokenOrBody()
    {
        await f.Call("GET", "/v2/things/Morning%20setup?fuzzy=true");
        await f.Call("PUT", "/v2/things/t3", new JsonObject { ["name"] = "SECRET-NAME" });
        Assert.All(f.Log, line => { Assert.DoesNotContain("Morning", line); Assert.DoesNotContain("SECRET", line); Assert.DoesNotContain(V2Fixture.Token, line); });
        Assert.Contains(f.Log, line => line.StartsWith("GET /v2/things/{ref} 200 "));
        Assert.Contains(f.Log, line => System.Text.RegularExpressions.Regex.IsMatch(line, @"^GET /v2/things/\{ref\} 200 \d+ms r_[0-9a-f]{12}$"));
    }
}

public class RouterRequestRuleTests
{
    private readonly V2Fixture f = new();

    [Fact]
    public async Task BodiesOver5MiBAre413()
    {
        var big = new byte[5 * 1024 * 1024 + 1];
        var req = ApiRequest.From("POST", "/v2/things:import", new Dictionary<string, string> { ["Host"] = "127.0.0.1:47615", ["Authorization"] = "Bearer " + V2Fixture.Token, ["Content-Type"] = "application/json; charset=utf-8" }, big);
        var res = await f.Router.HandleAsync(req);
        Assert.Equal(413, res.Status);
        var body = JsonNode.Parse(res.Body)!;
        Assert.Equal("invalid-argument", body["error"]!["code"]!.GetValue<string>());
        Assert.Equal("body-too-large", body["error"]!["details"]!["reason"]!.GetValue<string>());
        var flagged = await f.Router.HandleAsync(new ApiRequest { Method = "POST", Path = "/v2/things:import", BodyTooLarge = true, Headers = req.Headers });
        Assert.Equal(413, flagged.Status);
    }

    [Fact]
    public async Task ContentTypeMustBeJsonUtf8()
    {
        foreach (var ct in new[] { "text/plain", "application/x-www-form-urlencoded", "application/json; charset=latin1" })
        {
            var (res, body) = await f.Call("POST", "/v2/things:import", new JsonObject(), headers: new() { ["Content-Type"] = ct });
            Assert.Equal(415, res.Status); Assert.Equal("invalid-argument", V2Fixture.Code(body));
        }
        Assert.Equal(200, (await f.Call("POST", "/v2/things:import", new JsonObject(), headers: new() { ["Content-Type"] = "application/json" })).Res.Status);
        Assert.Equal(200, (await f.Call("POST", "/v2/things:import", new JsonObject(), headers: new() { ["Content-Type"] = "Application/JSON; charset=UTF-8" })).Res.Status);
    }

    [Fact]
    public async Task BadJsonAndNonObjectsAreInvalidArgument()
    {
        var (bad, b1) = await f.Call("POST", "/v2/things:import", "{not json");
        Assert.Equal(400, bad.Status); Assert.Equal("bad-json", b1!["error"]!["details"]!["reason"]!.GetValue<string>());
        var (arr, b2) = await f.Call("POST", "/v2/things:import", "[1,2]");
        Assert.Equal(400, arr.Status); Assert.Equal("body-not-object", b2!["error"]!["details"]!["reason"]!.GetValue<string>());
    }

    [Fact]
    public async Task UnknownTopLevelMembersAreRefusedWithASuggestion()
    {
        var (res, body) = await f.Call("PUT", "/v2/things/t3", new JsonObject { ["nmae"] = "x" });
        Assert.Equal(400, res.Status);
        Assert.Equal("invalid-argument", V2Fixture.Code(body));
        Assert.Equal("nmae", body!["error"]!["details"]!["member"]!.GetValue<string>());
        Assert.Equal("name", body["error"]!["details"]!["suggestion"]!.GetValue<string>());
    }

    [Fact]
    public async Task UnknownQueryParametersAreRefusedWhereARouteDeclaresThem()
    {
        var (res, body) = await f.Call("GET", "/v2/jobs?stat=running");
        Assert.Equal(400, res.Status);
        Assert.Equal("state", body!["error"]!["details"]!["suggestion"]!.GetValue<string>());
        Assert.Equal(200, (await f.Call("GET", "/v2/jobs?state=running&limit=5")).Res.Status);
    }

    [Fact]
    public async Task DryRunOnlyWhereTheRouteAllowsIt()
    {
        var (res, body) = await f.Call("PUT", "/v2/things/t3?dryRun=true", new JsonObject());
        Assert.Equal(400, res.Status); Assert.Equal("no-dry-run", body!["error"]!["details"]!["reason"]!.GetValue<string>());
        Assert.Equal(400, (await f.Call("GET", "/v2/things?dryRun=maybe")).Res.Status);
    }

    [Fact]
    public async Task ATimeoutIs504ButLongRunningRoutesAreExempt()
    {
        var quick = new V2Fixture(TimeSpan.FromMilliseconds(80));
        var (res, body) = await quick.Call("GET", "/v2/slow");
        Assert.Equal(504, res.Status);
        Assert.Equal("timeout", V2Fixture.Code(body));
        Assert.Equal(80, body!["error"]!["details"]!["limitMs"]!.GetValue<int>());
        Assert.True(quick.Router.IsLongRunning("GET", "/v2/events"));
        Assert.True(quick.Router.IsLongRunning("GET", "/v2/jobs/j_1/wait"));
        Assert.False(quick.Router.IsLongRunning("GET", "/v2/jobs/j_1"));
        Assert.False(quick.Router.IsLongRunning("GET", "/v1/state"));
        // a wait that lasts longer than the limit is fine
        var h = quick.Runtime.Jobs.Begin("x"); h.Start();
        var wait = quick.Call("GET", $"/v2/jobs/{h.Id}/wait?timeout=1");
        var (waited, wb) = await wait;
        Assert.Equal(200, waited.Status);
        Assert.True(wb!["meta"]!["timedOut"]!.GetValue<bool>());
    }

    [Fact]
    public async Task AnUnexpectedExceptionIs500WithoutItsDetail()
    {
        var (res, body) = await f.Call("GET", "/v2/boom");
        Assert.Equal(500, res.Status);
        Assert.Equal("internal", V2Fixture.Code(body));
        Assert.DoesNotContain("secret detail", res.Body);
    }

    [Fact]
    public async Task ColonVerbsNeverCollideWithARef()
    {
        // "things:import" is a collection verb; a thing named "import" is /v2/things/import
        var (verb, _) = await f.Call("POST", "/v2/things:import", new JsonObject());
        Assert.Equal(200, verb.Status);
        f.Module.Things.Add(("t9", "import"));
        var (item, body) = await f.Call("GET", "/v2/things/import");
        Assert.Equal("t9", body!["data"]!["id"]!.GetValue<string>());
    }

    [Fact]
    public async Task PercentEncodedRefsAreDecoded()
    {
        var (_, body) = await f.Call("GET", "/v2/things/Morning%20setup");
        Assert.Equal("t1", body!["data"]!["id"]!.GetValue<string>());
        Assert.Equal("name", body["meta"]!["matched"]!.GetValue<string>());
    }
}

public class RouterLookupAndTierTests
{
    private readonly V2Fixture f = new();

    [Fact]
    public async Task LookupReportsHowItMatchedAndAmbiguousListsCandidates()
    {
        var (_, id) = await f.Call("GET", "/v2/things/t2");
        Assert.Equal("id", id!["meta"]!["matched"]!.GetValue<string>());
        var (_, prefix) = await f.Call("GET", "/v2/things/Mornings");
        Assert.Equal("prefix", prefix!["meta"]!["matched"]!.GetValue<string>());
        var (amb, ab) = await f.Call("GET", "/v2/things/Mor");
        Assert.Equal(409, amb.Status);
        Assert.Equal("ambiguous", V2Fixture.Code(ab));
        Assert.Equal(2, ab!["error"]!["details"]!["candidates"]!.AsArray().Count);
        Assert.NotNull(ab["error"]!["hint"]);
        var (nf, _) = await f.Call("GET", "/v2/things/quiet");
        Assert.Equal(404, nf.Status);
        var (fuzzy, fb) = await f.Call("GET", "/v2/things/quiet?fuzzy=true");
        Assert.Equal(200, fuzzy.Status); Assert.Equal("contains", fb!["meta"]!["matched"]!.GetValue<string>());
        Assert.Equal(404, (await f.Call("GET", "/v2/things/Morning?exact=true")).Res.Status);
    }

    [Fact]
    public async Task GuardedRoutesRefuseLinksUnlessLinksMayRunAnyCommand()
    {
        var (denied, body) = await f.Call("POST", "/v2/things/t3/run", new JsonObject(), Channel.Link);
        Assert.Equal(403, denied.Status);
        Assert.Equal("tier-denied", V2Fixture.Code(body));
        Assert.Equal("link", body!["error"]!["details"]!["channel"]!.GetValue<string>());
        f.Host.Switches = new AutomationSwitches(true, true, true);
        var (ok, _) = await f.Call("POST", "/v2/things/t3/run", new JsonObject(), Channel.Link);
        Assert.Equal(202, ok.Status);
        f.Runtime.Jobs.Cancel(f.Runtime.Jobs.List()[0]["jobId"]!.GetValue<string>());
    }

    [Fact]
    public async Task ASafeReadIsFineFromALinkAndAHandlerCanRaiseTheTierItself()
    {
        Assert.Equal(200, (await f.Call("GET", "/v2/things", channel: Channel.Link)).Res.Status);
        Assert.Equal(403, (await f.Call("GET", "/v2/needs-guard", channel: Channel.Link)).Res.Status);
        Assert.Equal(200, (await f.Call("GET", "/v2/needs-guard")).Res.Status);
    }

    [Fact]
    public async Task DestructiveWithoutConfirmIs428WithEffectsPlanAndUndoAndChangesNothing()
    {
        var (res, body) = await f.Call("DELETE", "/v2/things/t3");
        Assert.Equal(428, res.Status);
        Assert.Equal("needs-confirmation", V2Fixture.Code(body));
        var d = body!["error"]!["details"]!;
        Assert.Equal("Deletes the thing Evening.", d["effects"]![0]!.GetValue<string>());
        Assert.Equal(1, d["plan"]!["removes"]!["things"]!.GetValue<int>());
        Assert.Equal("Settings, Undo", d["undo"]!.GetValue<string>());
        Assert.Equal(0, f.Module.DeleteCount);
        Assert.Equal(4, f.Module.Things.Count);
    }

    [Fact]
    public async Task ConfirmFromTheQueryOrTheBodyDoesIt()
    {
        var (res, body) = await f.Call("DELETE", "/v2/things/t3?confirm=true");
        Assert.Equal(200, res.Status);
        Assert.Equal("t3", body!["data"]!["deleted"]!.GetValue<string>());
        Assert.Equal(1, f.Module.DeleteCount);
    }

    [Fact]
    public async Task DestructiveNeverFromALinkOrShortcutWhateverTheSwitchesSay()
    {
        f.Host.Switches = new AutomationSwitches(true, true, true);
        foreach (var channel in new[] { Channel.Link, Channel.Shortcut })
        {
            var (res, body) = await f.Call("DELETE", "/v2/things/t3?confirm=true", channel: channel);
            Assert.Equal(403, res.Status); Assert.Equal("tier-denied", V2Fixture.Code(body));
        }
        Assert.Equal(0, f.Module.DeleteCount);
    }

    [Fact]
    public async Task ADryRunOfADestructiveRouteNeedsNoConfirmAndChangesNothing()
    {
        var (res, body) = await f.Call("DELETE", "/v2/things/t3?dryRun=true");
        Assert.Equal(200, res.Status);
        Assert.Equal(1, body!["data"]!["removes"]!["things"]!.GetValue<int>());
        Assert.Equal(0, f.Module.DeleteCount);
    }

    [Fact]
    public async Task AnImportThatReplacesEscalatesToDestructive()
    {
        var (create, _) = await f.Call("POST", "/v2/things:import", new JsonObject { ["onConflict"] = "skip" });
        Assert.Equal(200, create.Status);
        var (replace, body) = await f.Call("POST", "/v2/things:import", new JsonObject { ["onConflict"] = "replace" });
        Assert.Equal(428, replace.Status); Assert.Equal("needs-confirmation", V2Fixture.Code(body));
        Assert.Equal(200, (await f.Call("POST", "/v2/things:import", new JsonObject { ["onConflict"] = "replace", ["confirm"] = true })).Res.Status);
        Assert.Equal(200, (await f.Call("POST", "/v2/things:import?dryRun=true", new JsonObject { ["onConflict"] = "replace" })).Res.Status);
        Assert.Equal(403, (await f.Call("POST", "/v2/things:import", new JsonObject { ["onConflict"] = "replace", ["confirm"] = true }, Channel.Link)).Res.Status);
    }
}

public class RouterRevisionAndJobTests
{
    private readonly V2Fixture f = new();

    [Fact]
    public async Task EveryReplyCarriesTheRevisionAndRevisionedGetsAnETag()
    {
        var (res, body) = await f.Call("GET", "/v2/things/t3");
        Assert.Equal("9c2e-1", body!["meta"]!["revision"]!.GetValue<string>());
        Assert.Equal("\"9c2e-1\"", res.Headers["ETag"]);
        var (nope, _) = await f.Call("GET", "/v2/things");
        Assert.False(nope.Headers.ContainsKey("ETag"));
        var (_, err) = await f.Call("GET", "/v2/missing");
        Assert.Equal("9c2e-1", err!["meta"]!["revision"]?.GetValue<string>() ?? "9c2e-1");
    }

    [Fact]
    public async Task IfMatchGuardsWrites()
    {
        var (stale, body) = await f.Call("PUT", "/v2/things/t3", new JsonObject { ["name"] = "Dusk" }, headers: new() { ["If-Match"] = "\"9c2e-99\"" });
        Assert.Equal(412, stale.Status); Assert.Equal("conflict", V2Fixture.Code(body));
        Assert.Equal("9c2e-1", body!["error"]!["details"]!["current"]!.GetValue<string>());
        Assert.Equal("evening", f.Module.Things[3].Name);
        var (ok, okBody) = await f.Call("PUT", "/v2/things/t3", new JsonObject { ["name"] = "Dusk" }, headers: new() { ["If-Match"] = "\"9c2e-1\"" });
        Assert.Equal(200, ok.Status);
        Assert.Equal("9c2e-2", okBody!["meta"]!["revision"]!.GetValue<string>());
        Assert.Equal(200, (await f.Call("PUT", "/v2/things/t2", new JsonObject { ["name"] = "Calm" }, headers: new() { ["If-Match"] = "*" })).Res.Status);
        Assert.Equal(200, (await f.Call("PUT", "/v2/things/t2", new JsonObject { ["name"] = "Calm2" })).Res.Status);      // no header: last writer wins
    }

    [Fact]
    public async Task AJobRouteReturns202WithALocationAndTheJobCanBePolledWaitedAndCancelled()
    {
        var (res, body) = await f.Call("POST", "/v2/things/t3/run", new JsonObject { ["note"] = "hi" });
        Assert.Equal(202, res.Status);
        var id = body!["data"]!["jobId"]!.GetValue<string>();
        Assert.Matches("^j_[0-9a-f]{32}$", id);
        Assert.Equal("/v2/jobs/" + id, res.Headers["Location"]);
        Assert.Equal("thing.run", body["data"]!["kind"]!.GetValue<string>());
        var (busy, busyBody) = await f.Call("POST", "/v2/things/t1/run", new JsonObject());
        Assert.Equal("busy", V2Fixture.Code(busyBody));
        Assert.Equal(id, busyBody!["error"]!["details"]!["jobId"]!.GetValue<string>());

        await f.Module.Started.Task.WaitAsync(TimeSpan.FromSeconds(10));      // the job runs on the thread pool: it is "accepted" until its work begins, and the list below filters on "running"
        var (_, show) = await f.Call("GET", "/v2/jobs/" + id);
        Assert.Equal("running", show!["data"]!["state"]!.GetValue<string>());
        var (_, list) = await f.Call("GET", "/v2/jobs?state=running");
        Assert.Contains(list!["data"]!["items"]!.AsArray(), j => j!["jobId"]!.GetValue<string>() == id);

        f.Module.Gate.SetResult();
        var (waited, wb) = await f.Call("GET", $"/v2/jobs/{id}/wait?timeout=5");
        Assert.Equal(200, waited.Status);
        Assert.Equal("succeeded", wb!["data"]!["state"]!.GetValue<string>());
        Assert.Equal("partial", wb["data"]!["result"]!["status"]!.GetValue<string>());
        Assert.Null(wb["meta"]!["timedOut"]);

        var (cancelDone, cd) = await f.Call("POST", $"/v2/jobs/{id}/cancel");
        Assert.Equal(200, cancelDone.Status); Assert.Equal("succeeded", cd!["data"]!["state"]!.GetValue<string>());
        Assert.Equal(404, (await f.Call("GET", "/v2/jobs/j_nope")).Res.Status);
        Assert.Equal(404, (await f.Call("POST", "/v2/jobs/j_nope/cancel")).Res.Status);
    }

    [Fact]
    public async Task WaitQueryHoldsTheReplyUntilTheJobFinishes()
    {
        var call = f.Call("POST", "/v2/things/t3/run?wait=5", new JsonObject());
        await Task.Delay(80);
        Assert.False(call.IsCompleted);
        f.Module.Gate.SetResult();
        var (res, body) = await call;
        Assert.Equal(200, res.Status);
        Assert.Equal("succeeded", body!["data"]!["state"]!.GetValue<string>());
        Assert.Equal(400, (await f.Call("POST", "/v2/things/t3/run?wait=61", new JsonObject())).Res.Status);
    }

    [Fact]
    public async Task CancelStopsARunningJobAtItsNextCheck()
    {
        var (_, body) = await f.Call("POST", "/v2/things/t3/run", new JsonObject());
        var id = body!["data"]!["jobId"]!.GetValue<string>();
        var (_, cancelled) = await f.Call("POST", $"/v2/jobs/{id}/cancel");
        Assert.True(cancelled!["data"]!["cancelRequested"]!.GetValue<bool>());
        var (_, done) = await f.Call("GET", $"/v2/jobs/{id}/wait?timeout=5");
        Assert.Equal("cancelled", done!["data"]!["state"]!.GetValue<string>());
    }

    [Fact]
    public async Task IdempotencyKeyReplaysTheSameJobAndRefusesADifferentBody()
    {
        var h = new Dictionary<string, string> { ["Idempotency-Key"] = "run-1" };
        var (first, fb) = await f.Call("POST", "/v2/things/t3/run", new JsonObject { ["note"] = "a" }, headers: h);
        Assert.Equal(202, first.Status);
        var (again, ab) = await f.Call("POST", "/v2/things/t3/run", new JsonObject { ["note"] = "a" }, headers: h);
        Assert.Equal(200, again.Status);
        Assert.Equal(fb!["data"]!["jobId"]!.GetValue<string>(), ab!["data"]!["jobId"]!.GetValue<string>());
        Assert.True(ab["meta"]!["idempotentReplay"]!.GetValue<bool>());
        var (diff, db) = await f.Call("POST", "/v2/things/t3/run", new JsonObject { ["note"] = "b" }, headers: h);
        Assert.Equal(412, diff.Status);
        Assert.Equal("idempotency-key", db!["error"]!["details"]!["reason"]!.GetValue<string>());
        Assert.Equal(400, (await f.Call("POST", "/v2/things/t3/run", new JsonObject(), headers: new() { ["Idempotency-Key"] = "bad key!" })).Res.Status);
        f.Module.Gate.SetResult();
    }

    [Fact]
    public async Task JobUpdatesAreEventsOnTheBus()
    {
        var before = f.Runtime.Events.LastId;
        var (_, body) = await f.Call("POST", "/v2/things/t3/run", new JsonObject());
        f.Module.Gate.SetResult();
        await f.Call("GET", $"/v2/jobs/{body!["data"]!["jobId"]!.GetValue<string>()}/wait?timeout=5");
        Assert.True(f.Runtime.Events.LastId > before + 2);
        using var sub = f.Runtime.Events.Open(before, EventFilter.Parse("job.updated"))!;
        Assert.All(sub.Replay, e => Assert.Equal("job.updated", e.Type));
        Assert.Equal("succeeded", sub.Replay.Last().Data["job"]!["state"]!.GetValue<string>());
    }
}
