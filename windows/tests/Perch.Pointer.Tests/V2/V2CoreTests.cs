using System.Text.Json.Nodes;
using Perch.Pointer.Core;
using Perch.Pointer.Core.V2;
using Xunit;

namespace Perch.Pointer.Tests.V2;

public class ErrorCodeTests
{
    [Theory]
    [InlineData("invalid-argument", 400, 2)] [InlineData("validation-failed", 422, 5)] [InlineData("unauthorized", 401, 4)] [InlineData("permission-denied", 403, 6)]
    [InlineData("tier-denied", 403, 6)] [InlineData("needs-confirmation", 428, 13)] [InlineData("not-found", 404, 8)] [InlineData("ambiguous", 409, 12)]
    [InlineData("conflict", 412, 10)] [InlineData("busy", 409, 10)] [InlineData("unsupported-on-platform", 501, 7)] [InlineData("timeout", 504, 9)]
    [InlineData("cancelled", 200, 11)] [InlineData("not-running", 503, 3)] [InlineData("internal", 500, 1)]
    public void EveryCodeHasItsStatusAndExit(string name, int http, int exit)
    {
        Assert.True(ErrorCodes.TryParse(name, out var code));
        Assert.Equal(name, ErrorCodes.Name(code));
        Assert.Equal(http, ErrorCodes.Http(code));
        Assert.Equal(exit, ErrorCodes.Exit(code));
        Assert.Equal(exit, ErrorCodes.ExitForName(name));
    }

    [Fact]
    public void TheTableCoversAllFifteenCodesAndExitCodesZeroToThirteen()
    {
        Assert.Equal(15, ErrorCodes.Names.Count);
        Assert.Equal(Enumerable.Range(0, 14), ErrorCodes.ExitTable.Select(e => e.Code));
        Assert.Equal(1, ErrorCodes.ExitForName("something-new"));
    }

    [Fact]
    public void ABusyServerIsA503WhenFull()
    {
        Assert.Equal(503, Failure.BusyWith("full", null, 503).HttpStatus);
        Assert.Equal(409, Failure.BusyWith("one job").HttpStatus);
    }
}

public class RefTests
{
    private static readonly (string Id, string Name)[] Items =
    {
        ("A1", "Morning setup"), ("B2", "Mornings, quiet"), ("C3", "Evening"), ("D4", "evening"), ("E5", "Deep work"),
    };

    private static RefMatch<(string Id, string Name)> R(string text, bool fuzzy = false, bool exact = false) =>
        Ref.Resolve(Items, text, "workspace", i => i.Id, i => i.Name, fuzzy, exact);

    private static Failure Fails(Action a) => Assert.Throws<ApiFailure>(a).Failure;

    [Fact]
    public void IdFirstThenExactNameThenUniquePrefix()
    {
        Assert.Equal(("A1", Matched.Id), (R("a1").Item.Id, R("a1").How));
        Assert.Equal(("E5", Matched.Name), (R("deep work").Item.Id, R("deep work").How));
        Assert.Equal(("E5", Matched.Prefix), (R("Deep").Item.Id, R("Deep").How));
        Assert.Equal("prefix", R("Deep").HowName);
    }

    [Fact]
    public void AnIdWinsOverANameThatSpellsTheSame()
    {
        var items = new[] { ("x", "one"), ("one", "two") };
        Assert.Equal("one", Ref.Resolve(items, "one", "thing", i => i.Item1, i => i.Item2).Item.Item1);
    }

    [Fact]
    public void TwoExactNamesDifferingOnlyInCaseAreAmbiguous()
    {
        var f = Fails(() => R("Evening"));
        Assert.Equal(ErrorCode.Ambiguous, f.Code);
        Assert.Equal(2, f.Details!["candidates"]!.AsArray().Count);
    }

    [Fact]
    public void ASharedPrefixIsAmbiguousAndListsCandidates()
    {
        var f = Fails(() => R("Mor"));
        Assert.Equal(ErrorCode.Ambiguous, f.Code);
        Assert.Equal("workspace", f.Details!["kind"]!.GetValue<string>());
        Assert.Equal("Mor", f.Details["ref"]!.GetValue<string>());
        Assert.Equal(new[] { "A1", "B2" }, f.Details["candidates"]!.AsArray().Select(c => c!["id"]!.GetValue<string>()));
    }

    [Fact]
    public void ContainsNeedsFuzzy()
    {
        Assert.Equal(ErrorCode.NotFound, Fails(() => R("work")).Code);
        Assert.Equal("E5", R("work", fuzzy: true).Item.Id);
        Assert.Equal("contains", R("work", fuzzy: true).HowName);
        Assert.Equal(ErrorCode.Ambiguous, Fails(() => R("ing", fuzzy: true)).Code);
    }

    [Fact]
    public void ExactStopsAfterTheNameStep()
    {
        Assert.Equal(ErrorCode.NotFound, Fails(() => R("Deep", exact: true)).Code);
        Assert.Equal("E5", R("Deep work", exact: true).Item.Id);
    }

    [Fact]
    public void AnEmptyRefIsInvalidAndTextIsTrimmed()
    {
        Assert.Equal(ErrorCode.InvalidArgument, Fails(() => R("   ")).Code);
        Assert.Equal("E5", R("  Deep work  ").Item.Id);
    }

    [Fact]
    public void AmbiguousCandidatesAreCappedAtTen()
    {
        var many = Enumerable.Range(0, 25).Select(i => ($"id{i}", $"Same {i}")).ToList();
        var f = Assert.Throws<ApiFailure>(() => Ref.Resolve(many, "Same", "thing", x => x.Item1, x => x.Item2)).Failure;
        Assert.Equal(10, f.Details!["candidates"]!.AsArray().Count);
    }
}

public class TierPolicyTests
{
    private static readonly AutomationSwitches Default = new();
    private static readonly AutomationSwitches Any = new(true, true, true);

    [Theory]
    [InlineData(Tier.Safe, Channel.Token, false, true)] [InlineData(Tier.Guarded, Channel.Token, false, true)] [InlineData(Tier.Destructive, Channel.Token, false, true)]
    [InlineData(Tier.Safe, Channel.Link, false, true)] [InlineData(Tier.Guarded, Channel.Link, false, false)] [InlineData(Tier.Guarded, Channel.Link, true, true)]
    [InlineData(Tier.Destructive, Channel.Link, true, false)] [InlineData(Tier.Destructive, Channel.Shortcut, true, false)]
    [InlineData(Tier.Safe, Channel.Shortcut, false, true)] [InlineData(Tier.Guarded, Channel.Shortcut, false, true)]
    [InlineData(Tier.Safe, Channel.None, false, false)]
    public void TheMatrix(Tier tier, Channel channel, bool linksRunAny, bool allowed)
    {
        var f = TierPolicy.Check(tier, channel, linksRunAny ? Any : Default);
        Assert.Equal(allowed, f == null);
        if (f != null) { Assert.Equal(ErrorCode.TierDenied, f.Code); Assert.Equal(Tiers.Name(tier), f.Details!["tier"]!.GetValue<string>()); }
    }
}

public class ConfigRevisionTests
{
    [Fact]
    public void BumpsAndMatches()
    {
        var r = new ConfigRevision("9c2e");
        Assert.Equal("9c2e-1", r.Current);
        Assert.Equal("9c2e-2", r.Bump());
        Assert.Null(r.CheckIfMatch(null));
        Assert.Null(r.CheckIfMatch("*"));
        Assert.Null(r.CheckIfMatch("\"9c2e-2\""));
        Assert.Null(r.CheckIfMatch("W/\"9c2e-2\""));
        Assert.Null(r.CheckIfMatch("\"nope\", \"9c2e-2\""));
        var stale = r.CheckIfMatch("\"9c2e-1\"")!;
        Assert.Equal(ErrorCode.Conflict, stale.Code);
        Assert.Equal("9c2e-1", stale.Details!["expected"]!.GetValue<string>());
        Assert.Equal("9c2e-2", stale.Details["current"]!.GetValue<string>());
    }

    [Fact]
    public void ARevisionFromAnotherRunNeverMatches()
    {
        var a = new ConfigRevision("aaaa"); var b = new ConfigRevision("bbbb");
        Assert.NotNull(b.CheckIfMatch("\"" + a.Current + "\""));
    }

    [Fact]
    public void BumpRaisesTheEvent()
    {
        var r = new ConfigRevision("1111"); string? seen = null;
        r.Bumped += v => seen = v;
        r.Bump();
        Assert.Equal("1111-2", seen);
    }
}

public class JobRegistryTests
{
    private static (JobRegistry R, FixedClock C, List<JsonObject> Updates) Make(int retain = 100)
    {
        var clock = new FixedClock(new DateTimeOffset(2026, 10, 27, 9, 0, 0, TimeSpan.FromHours(11)));
        var n = 0; var updates = new List<JsonObject>();
        var r = new JobRegistry(clock, () => (++n).ToString("x32"), retain) { Updated = updates.Add };
        return (r, clock, updates);
    }

    [Fact]
    public void LifecycleAcceptedRunningSucceeded()
    {
        var (r, clock, updates) = Make();
        var h = r.Begin("workspace.run", new JobTarget("workspace", "w1", "Morning"));
        var j = r.Get(h.Id)!;
        Assert.Equal("j_00000000000000000000000000000001", h.Id);
        Assert.Equal("accepted", j["state"]!.GetValue<string>());
        Assert.Null(j["startedAt"]);
        Assert.Equal(1, j["updateSeq"]!.GetValue<long>());
        clock.Advance(TimeSpan.FromSeconds(2));
        h.Start(); h.Progress(1, 2, "Safari");
        j = r.Get(h.Id)!;
        Assert.Equal("running", j["state"]!.GetValue<string>());
        Assert.Equal("2026-10-27T09:00:02+11:00", j["startedAt"]!.GetValue<string>());
        Assert.Equal("Safari", j["progress"]!["label"]!.GetValue<string>());
        h.Item(new JsonObject { ["item"] = new JsonObject { ["id"] = "i1" }, ["outcome"] = "moved" });
        clock.Advance(TimeSpan.FromSeconds(3));
        h.Finish();
        j = r.Get(h.Id)!;
        Assert.Equal("succeeded", j["state"]!.GetValue<string>());
        Assert.Equal("ok", j["result"]!["status"]!.GetValue<string>());
        Assert.Equal(1, j["result"]!["counts"]!["moved"]!.GetValue<int>());
        Assert.NotNull(j["finishedAt"]);
        Assert.True(updates.Count >= 5);
        Assert.True(updates.Zip(updates.Skip(1)).All(p => p.First["jobId"]!.GetValue<string>() != p.Second["jobId"]!.GetValue<string>() || p.First["updateSeq"]!.GetValue<long>() < p.Second["updateSeq"]!.GetValue<long>()));
    }

    [Fact]
    public void AFailedItemMakesTheResultPartial()
    {
        var (r, _, _) = Make();
        var h = r.Begin("workspace.run"); h.Start();
        h.Item(new JsonObject { ["item"] = new JsonObject { ["id"] = "a" }, ["outcome"] = "launched" });
        h.Item(new JsonObject { ["item"] = new JsonObject { ["id"] = "b" }, ["outcome"] = "failed" });
        h.Finish();
        var j = r.Get(h.Id)!;
        Assert.Equal("succeeded", j["state"]!.GetValue<string>());
        Assert.Equal("partial", j["result"]!["status"]!.GetValue<string>());
        Assert.Equal(1, Render_JobExit(j));
    }

    private static int Render_JobExit(JsonObject j) => Perch.Pointer.Core.Cli.Render.JobExit(j);

    [Fact]
    public void FailureKeepsTheErrorAndCancelIsCooperative()
    {
        var (r, _, _) = Make();
        var f = r.Begin("backup.create"); f.Start();
        f.Fail(new Failure(ErrorCode.Timeout, "Too slow."));
        Assert.Equal("failed", r.Get(f.Id)!["state"]!.GetValue<string>());
        Assert.Equal("timeout", r.Get(f.Id)!["error"]!["code"]!.GetValue<string>());
        Assert.Equal(9, Render_JobExit(r.Get(f.Id)!));

        var h = r.Begin("workspace.run"); h.Start();
        var hooked = false; h.OnCancel(() => hooked = true);
        var cancelled = r.Cancel(h.Id)!;
        Assert.True(hooked);
        Assert.True(cancelled["cancelRequested"]!.GetValue<bool>());
        Assert.Equal("running", cancelled["state"]!.GetValue<string>());         // not yet: the runner has not reached its check
        Assert.True(h.CancelRequested); Assert.True(h.CancelToken.IsCancellationRequested);
        h.MarkCancelled();
        Assert.Equal("cancelled", r.Get(h.Id)!["state"]!.GetValue<string>());
        Assert.Equal(11, Render_JobExit(r.Get(h.Id)!));
        Assert.Equal("cancelled", r.Cancel(h.Id)!["state"]!.GetValue<string>());   // cancelling a finished job is a no-op
        Assert.Null(r.Cancel("j_nope"));
    }

    [Fact]
    public void ASingletonKindAllowsOneActiveJob()
    {
        var (r, _, _) = Make();
        var first = r.Begin("workspace.run", singleton: true);
        var busy = Assert.Throws<ApiFailure>(() => r.Begin("workspace.run", singleton: true)).Failure;
        Assert.Equal(ErrorCode.Busy, busy.Code);
        Assert.Equal(first.Id, busy.Details!["jobId"]!.GetValue<string>());
        r.Begin("macro.run", singleton: true);                      // another kind is fine
        first.Start(); first.Finish();
        r.Begin("workspace.run", singleton: true);                  // once finished, a new one may start
    }

    [Fact]
    public void KeepsTheNewestHundredFinishedAndDropsOldOnes()
    {
        var (r, clock, _) = Make(retain: 3);
        var ids = new List<string>();
        for (var i = 0; i < 5; i++) { var h = r.Begin("x"); h.Start(); h.Finish(); ids.Add(h.Id); }
        var active = r.Begin("y");
        r.List();                                                    // prunes
        Assert.Null(r.Get(ids[0])); Assert.Null(r.Get(ids[1]));
        Assert.NotNull(r.Get(ids[2])); Assert.NotNull(r.Get(ids[4]));
        Assert.NotNull(r.Get(active.Id));
        clock.Advance(TimeSpan.FromHours(2));
        Assert.Null(r.Get(ids[4]));                                  // older than an hour
        Assert.NotNull(r.Get(active.Id));                            // active jobs stay
    }

    [Fact]
    public async Task WaitReturnsWhenFinishedOrWhenSeqPassesSinceOrTimesOut()
    {
        var (r, _, _) = Make();
        var h = r.Begin("workspace.run"); h.Start();
        var seq = r.Get(h.Id)!["updateSeq"]!.GetValue<long>();
        var timedOut = await r.WaitAsync(h.Id, TimeSpan.FromMilliseconds(60), null, default);
        Assert.True(timedOut.TimedOut); Assert.Equal("running", timedOut.Job!["state"]!.GetValue<string>());

        var waiting = r.WaitAsync(h.Id, TimeSpan.FromSeconds(5), seq, default);
        await Task.Delay(30);
        h.Progress(1, 3, "one");
        var update = await waiting;
        Assert.False(update.TimedOut);
        Assert.True(update.Job!["updateSeq"]!.GetValue<long>() > seq);

        var finish = r.WaitAsync(h.Id, TimeSpan.FromSeconds(5), null, default);
        h.Finish();
        Assert.Equal("succeeded", (await finish).Job!["state"]!.GetValue<string>());
        Assert.Null((await r.WaitAsync("j_nope", TimeSpan.FromMilliseconds(10), null, default)).Job);
    }

    [Fact]
    public async Task LaunchRunsOffTheRequestAndTurnsExceptionsIntoFailures()
    {
        var (r, _, _) = Make();
        var ok = r.Launch("a", null, async h => { h.Progress(1, 1); await Task.Yield(); });
        var bad = r.Launch("b", null, _ => throw new InvalidOperationException("boom"));
        var typed = r.Launch("c", null, _ => throw Failure.NotFound("workspace", "x").Throw());
        foreach (var h in new[] { ok, bad, typed }) await r.WaitAsync(h.Id, TimeSpan.FromSeconds(5), null, default);
        Assert.Equal("succeeded", r.Get(ok.Id)!["state"]!.GetValue<string>());
        Assert.Equal("failed", r.Get(bad.Id)!["state"]!.GetValue<string>());
        Assert.Equal("internal", r.Get(bad.Id)!["error"]!["code"]!.GetValue<string>());
        Assert.DoesNotContain("boom", r.Get(bad.Id)!.ToJsonString());
        Assert.Equal("not-found", r.Get(typed.Id)!["error"]!["code"]!.GetValue<string>());
    }
}

public class IdempotencyTests
{
    [Fact]
    public void SameKeySameRequestReplaysAndADifferentBodyConflicts()
    {
        var clock = new FixedClock(DateTimeOffset.Now);
        var s = new IdempotencyStore(clock);
        var hash = IdempotencyStore.Hash(new byte[] { 1 });
        Assert.Equal(IdempotencyStore.Outcome.Miss, s.Check("k", "POST /a", hash).Outcome);
        s.Remember("k", "POST /a", hash, "j_1");
        Assert.Equal((IdempotencyStore.Outcome.Replay, "j_1"), s.Check("k", "POST /a", hash));
        Assert.Equal(IdempotencyStore.Outcome.Conflict, s.Check("k", "POST /a", IdempotencyStore.Hash(new byte[] { 2 })).Outcome);
        Assert.Equal(IdempotencyStore.Outcome.Conflict, s.Check("k", "POST /b", hash).Outcome);
        clock.Advance(TimeSpan.FromMinutes(11));
        Assert.Equal(IdempotencyStore.Outcome.Miss, s.Check("k", "POST /a", hash).Outcome);
    }

    [Theory] [InlineData("abc-123_X", true)] [InlineData("", false)] [InlineData("has space", false)] [InlineData("bad/slash", false)]
    public void KeyShape(string key, bool ok) => Assert.Equal(ok, IdempotencyStore.ValidKey(key));
}

public class FeatureWatcherTests
{
    private static JsonObject State(bool focus, string? detail = null, bool awake = false) => new AutomationState
    {
        FocusDim = new AutomationFeature(focus), KeepAwake = new AutomationFeature(awake, detail),
    }.ToJson();

    [Fact]
    public void NothingWithoutAnEarlierState() => Assert.Empty(FeatureWatcher.Diff(null, State(true)));

    [Fact]
    public void OnlyTheFeaturesThatChangedProduceEvents()
    {
        var events = FeatureWatcher.Diff(State(false), State(true, "30 minutes", awake: true)).ToList();
        Assert.Equal(new[] { "focusDim", "keepAwake" }, events.Select(e => e["feature"]!.GetValue<string>()).OrderBy(x => x));
        Assert.True(events.Single(e => e["feature"]!.GetValue<string>() == "focusDim")["on"]!.GetValue<bool>());
        Assert.Equal("30 minutes", events.Single(e => e["feature"]!.GetValue<string>() == "keepAwake")["detail"]!.GetValue<string>());
        Assert.Empty(FeatureWatcher.Diff(State(true), State(true)));
    }

    [Fact]
    public async Task PollPublishesToTheBus()
    {
        var clock = new FixedClock(DateTimeOffset.Now);
        var bus = new EventBus(clock, "e");
        var host = new FakeHost();
        var watcher = new FeatureWatcher(host, bus);
        await watcher.PollAsync();                               // remembers
        Assert.Equal(1, bus.LastId);
        host.KeepAwakeOn = true;
        await watcher.PollAsync();
        Assert.Equal(2, bus.LastId);
        await watcher.PollAsync();
        Assert.Equal(2, bus.LastId);
    }
}
