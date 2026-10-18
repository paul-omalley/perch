using System.Text.Json;
using Perch.Sync.Core;
using Xunit;

namespace Perch.Sync.Tests;

public class SyncTests
{
    private static readonly Uri Folder = new("https://sync.example.com/perch-sync");
    private static JsonElement V(string s) => T.S(s);
    private static Dictionary<string, JsonElement> D(params (string K, string V)[] items) => T.Items(items);

    private static SyncEngine Engine(FakeDav dav, string host, bool conditional = true) =>
        new(new WebDavClient(new WebDavConfig(Folder, "paul", "secret"), dav), host, $"PC {host}", conditional);

    // ---- merge

    [Fact]
    public void AnItemChangedOnOneSideTakesThatSide()
    {
        var b = D(("a", "1"), ("b", "1"), ("c", "1"));
        var r = SyncMerge.Merge(b, D(("a", "2"), ("b", "1"), ("c", "1")), D(("a", "1"), ("b", "3"), ("c", "1")));
        Assert.True(PerchJson.SameItems(D(("a", "2"), ("b", "3"), ("c", "1")), r.Merged));
        Assert.Equal(new[] { "a" }, r.FromLocal);
        Assert.Equal(new[] { "b" }, r.FromRemote);
        Assert.Empty(r.Conflicts);
    }

    [Fact]
    public void ADeletionIsAChangeAndTravels()
    {
        var b = D(("a", "1"), ("b", "1"));
        var here = SyncMerge.Merge(b, D(("b", "1")), b);                                           // deleted here
        Assert.True(PerchJson.SameItems(D(("b", "1")), here.Merged));
        Assert.Equal(new[] { "a" }, here.FromLocal);
        var there = SyncMerge.Merge(b, b, D(("a", "1")));                                          // deleted there
        Assert.True(PerchJson.SameItems(D(("a", "1")), there.Merged));
        Assert.Equal(new[] { "b" }, there.FromRemote);
    }

    [Fact]
    public void BothSidesChangingTheSameItemDifferentlyIsAConflictNotAGuess()
    {
        var b = D(("a", "1"));
        var r = SyncMerge.Merge(b, D(("a", "2")), D(("a", "3")));
        var c = Assert.Single(r.Conflicts);
        Assert.Equal("a", c.Key);
        Assert.Equal("\"2\"", c.Local!.Value.GetRawText());
        Assert.Equal("\"3\"", c.Remote!.Value.GetRawText());
        Assert.Equal("2", r.Merged["a"].GetString());                                              // kept as it is here until chosen
        Assert.Equal("3", SyncMerge.Merge(b, D(("a", "2")), D(("a", "3")), new Dictionary<string, SyncChoice> { ["a"] = SyncChoice.Theirs }).Merged["a"].GetString());
        Assert.Equal("2", SyncMerge.Merge(b, D(("a", "2")), D(("a", "3")), new Dictionary<string, SyncChoice> { ["a"] = SyncChoice.Mine }).Merged["a"].GetString());
        Assert.Empty(SyncMerge.Merge(b, D(("a", "2")), D(("a", "2"))).Conflicts);                  // the same change on both sides
        Assert.Single(SyncMerge.Merge(b, D(("a", "2")), D()).Conflicts);                           // a change against a deletion is a conflict too
    }

    [Fact]
    public void NumbersCompareAsTheMacComparesThem_AndObjectKeyOrderDoesNotMatter()
    {
        Assert.True(PerchJson.DeepEquals(T.J("{\"a\":1,\"b\":[1.0,2]}"), T.J("{\"b\":[1,2.0],\"a\":1.0}")));
        Assert.False(PerchJson.DeepEquals(T.J("{\"a\":1}"), T.J("{\"a\":true}")));
        Assert.False(PerchJson.DeepEquals(T.J("[1,2]"), T.J("[2,1]")));
    }

    // ---- the engine

    [Fact]
    public async Task TheFirstPcCreatesTheCopyAndLaterSyncsCostAlmostNothing()
    {
        var dav = new FakeDav(); var a = Engine(dav, "A");
        var items = D(("x", "1"));
        var first = await a.SyncAsync(items, null);
        Assert.Equal(SyncResult.Kinds.Created, first.Kind);
        Assert.True(PerchJson.SameItems(items, dav.Current!.Values));
        var second = await a.SyncAsync(items, first.Base);
        Assert.Equal(SyncResult.Kinds.UpToDate, second.Kind);
        Assert.Equal("GET state.json -> 304", dav.Log.Last());                                     // an unchanged copy is not downloaded again
    }

    [Fact]
    public async Task ASecondPcMustChooseBeforeAnythingIsWritten()
    {
        var dav = new FakeDav(); var a = Engine(dav, "A"); var b = Engine(dav, "B");
        await a.SyncAsync(D(("x", "1")), null);
        var revision = dav.Current!.Revision;
        var result = await b.SyncAsync(D(("y", "B")), null);
        Assert.Equal(SyncResult.Kinds.NeedsChoice, result.Kind);
        Assert.Equal(1, result.LocalCount);
        Assert.Equal(1, result.Remote!.Items);
        Assert.Equal("PC A", result.Remote.WriterName);
        Assert.Equal(revision, dav.Current!.Revision);
        Assert.True(PerchJson.SameItems(D(("x", "1")), dav.Current.Values));                       // nothing was pushed

        var merged = await b.SyncAsync(D(("y", "B")), null, FirstSyncChoice.Merge);
        Assert.Equal(SyncResult.Kinds.Merged, merged.Kind);
        Assert.True(PerchJson.SameItems(D(("x", "1"), ("y", "B")), merged.Items));
        Assert.True(PerchJson.SameItems(D(("x", "1"), ("y", "B")), dav.Current!.Values));

        var adopt = await Engine(dav, "C").SyncAsync(D(("z", "C")), null, FirstSyncChoice.UseSyncedCopy);
        Assert.Equal(SyncResult.Kinds.Pulled, adopt.Kind);
        Assert.True(PerchJson.SameItems(D(("x", "1"), ("y", "B")), adopt.Items));
        Assert.False(dav.Current.Values.ContainsKey("z"));
    }

    [Fact]
    public async Task UsingThisPcReplacesTheSyncedCopyOnlyOnRequest()
    {
        var dav = new FakeDav(); var a = Engine(dav, "A"); var b = Engine(dav, "B");
        await a.SyncAsync(D(("x", "1")), null);
        var result = await b.SyncAsync(D(("y", "B")), null, FirstSyncChoice.UseThisPc);
        Assert.Equal(SyncResult.Kinds.Pushed, result.Kind);
        Assert.True(PerchJson.SameItems(D(("y", "B")), dav.Current!.Values));
    }

    [Fact]
    public async Task TwoPcsChangingDifferentThingsBothKeepTheirChanges()
    {
        var dav = new FakeDav(); var a = Engine(dav, "A"); var b = Engine(dav, "B");
        var start = D(("one", "1"), ("two", "1"));
        var aBase = (await a.SyncAsync(start, null)).Base;
        var bBase = (await b.SyncAsync(start, null, FirstSyncChoice.Merge)).Base;
        var aPush = await a.SyncAsync(D(("one", "A"), ("two", "1")), aBase);
        Assert.Equal(SyncResult.Kinds.Pushed, aPush.Kind);
        var bMerge = await b.SyncAsync(D(("one", "1"), ("two", "B")), bBase);
        Assert.Equal(SyncResult.Kinds.Merged, bMerge.Kind);
        Assert.True(PerchJson.SameItems(D(("one", "A"), ("two", "B")), bMerge.Items));
        Assert.Equal(new[] { "one" }, bMerge.FromRemote);
        var aPull = await a.SyncAsync(aPush.Items, aPush.Base);
        Assert.Equal(SyncResult.Kinds.Pulled, aPull.Kind);
        Assert.True(PerchJson.SameItems(D(("one", "A"), ("two", "B")), aPull.Items));
    }

    [Fact]
    public async Task ARealConflictSendsNothingUntilYouChoose()
    {
        var dav = new FakeDav(); var a = Engine(dav, "A"); var b = Engine(dav, "B");
        var aBase = (await a.SyncAsync(D(("k", "0")), null)).Base;
        var bBase = (await b.SyncAsync(D(("k", "0")), null, FirstSyncChoice.Merge)).Base;
        await a.SyncAsync(D(("k", "A")), aBase);
        var revision = dav.Current!.Revision;
        var clash = await b.SyncAsync(D(("k", "B")), bBase);
        Assert.Equal(SyncResult.Kinds.Conflicts, clash.Kind);
        var c = Assert.Single(clash.Conflicts);
        Assert.Equal("B", c.Local!.Value.GetString());
        Assert.Equal("A", c.Remote!.Value.GetString());
        Assert.Equal(revision, dav.Current.Revision);
        Assert.Equal("A", dav.Current.Values["k"].GetString());
        var chosen = await b.SyncAsync(D(("k", "B")), bBase, null, new Dictionary<string, SyncChoice> { ["k"] = SyncChoice.Mine });
        Assert.Equal(SyncResult.Kinds.Pushed, chosen.Kind);
        Assert.Equal("B", dav.Current.Values["k"].GetString());
    }

    [Fact]
    public async Task AWriteRacingAnotherPcIsRetriedAndNothingIsLost()
    {
        var dav = new FakeDav(); var a = Engine(dav, "A"); var b = Engine(dav, "B");
        await a.SyncAsync(D(("one", "1"), ("two", "1")), null);
        var bBase = (await b.SyncAsync(D(("one", "1"), ("two", "1")), null, FirstSyncChoice.Merge)).Base;
        // B reads, then A writes before B's write lands.
        dav.BeforePut = () =>
        {
            var doc = dav.Current!;
            doc.Items["one"] = new SyncDocument.Entry { Value = V("A"), ModifiedAt = DateTimeOffset.UtcNow, WriterID = "A" };
            doc.Revision++;
            dav.Overwrite(doc);
        };
        var result = await b.SyncAsync(D(("one", "1"), ("two", "B")), bBase);
        Assert.True(PerchJson.SameItems(D(("one", "A"), ("two", "B")), result.Items));
        Assert.True(PerchJson.SameItems(D(("one", "A"), ("two", "B")), dav.Current!.Values));      // neither side lost its change
    }

    [Fact]
    public async Task AServerThatCannotRefuseAStaleWriteIsCheckedJustBefore()
    {
        var dav = new FakeDav { HonoursPreconditions = false };
        var a = Engine(dav, "A", false); var b = Engine(dav, "B", false);
        await a.SyncAsync(D(("one", "1")), null);
        var bBase = (await b.SyncAsync(D(("one", "1")), null, FirstSyncChoice.Merge)).Base;
        dav.BeforeCheck = () =>
        {
            var doc = dav.Current!;
            doc.Items["other"] = new SyncDocument.Entry { Value = V("A"), ModifiedAt = DateTimeOffset.UtcNow, WriterID = "A" };
            doc.Revision++;
            dav.Overwrite(doc);
        };
        var result = await b.SyncAsync(D(("one", "B")), bBase);
        Assert.True(PerchJson.SameItems(D(("one", "B"), ("other", "A")), dav.Current!.Values));
        Assert.Equal("A", result.Items["other"].GetString());
    }

    [Fact]
    public async Task ADeletionTravelsToTheOtherPc()
    {
        var dav = new FakeDav(); var a = Engine(dav, "A"); var b = Engine(dav, "B");
        var start = D(("keep", "1"), ("drop", "1"));
        var aBase = (await a.SyncAsync(start, null)).Base;
        var bBase = (await b.SyncAsync(start, null, FirstSyncChoice.Merge)).Base;
        await a.SyncAsync(D(("keep", "1")), aBase);
        var result = await b.SyncAsync(start, bBase);
        Assert.Equal(SyncResult.Kinds.Pulled, result.Kind);
        Assert.True(PerchJson.SameItems(D(("keep", "1")), result.Items));
    }

    [Fact]
    public async Task ALostServerCopyIsRecreatedNotTreatedAsEveryoneDeletingEverything()
    {
        var dav = new FakeDav(); var a = Engine(dav, "A");
        var baseState = (await a.SyncAsync(D(("x", "1")), null)).Base;
        dav.Files.Clear(); dav.ETags.Clear();
        var result = await a.SyncAsync(D(("x", "1")), baseState);
        Assert.Equal(SyncResult.Kinds.Created, result.Kind);
        Assert.True(PerchJson.SameItems(D(("x", "1")), dav.Current!.Values));
    }

    [Fact]
    public async Task ACopyFromANewerPerchOrGarbageIsRefused()
    {
        var dav = new FakeDav(); var a = Engine(dav, "A");
        await a.SyncAsync(D(("x", "1")), null);
        var doc = dav.Current!; doc.SchemaVersion = 99; dav.Overwrite(doc);
        var newer = await Assert.ThrowsAsync<WebDavException>(() => a.SyncAsync(D(("x", "1")), null));
        Assert.Equal(WebDavErrorKind.NewerFormat, newer.Kind);
        dav.Files["state.json"] = System.Text.Encoding.UTF8.GetBytes("not json");
        var junk = await Assert.ThrowsAsync<WebDavException>(() => a.SyncAsync(D(("x", "1")), null));
        Assert.Equal(WebDavErrorKind.Unreadable, junk.Kind);
        dav.Files["state.json"] = System.Text.Encoding.UTF8.GetBytes("{\"format\":\"something-else\",\"schemaVersion\":1,\"revision\":1,\"updatedAt\":\"2026-01-01T00:00:00Z\",\"writerID\":\"x\",\"writerName\":\"x\",\"items\":{}}");
        await Assert.ThrowsAsync<WebDavException>(() => a.SyncAsync(D(("x", "1")), null));
    }

    [Fact]
    public async Task EntriesRememberWhoChangedThemAndWhen()
    {
        var dav = new FakeDav(); var a = Engine(dav, "A"); var b = Engine(dav, "B");
        await a.SyncAsync(D(("one", "1"), ("two", "1")), null);
        var bBase = (await b.SyncAsync(D(("one", "1"), ("two", "1")), null, FirstSyncChoice.Merge)).Base;
        await b.SyncAsync(D(("one", "1"), ("two", "2")), bBase);
        Assert.Equal("B", dav.Current!.Items["two"].WriterID);
        Assert.Equal("A", dav.Current.Items["one"].WriterID);
    }

    [Fact]
    public async Task TheLocalBaseSurvivesBeingSavedAndRead()
    {
        var dav = new FakeDav(); var a = Engine(dav, "A");
        var result = await a.SyncAsync(D(("x", "1")), null);
        var again = SyncBase.TryParse(result.Base!.ToBytes())!;
        Assert.Equal(result.Base.ETag, again.ETag);
        Assert.Equal(result.Base.Revision, again.Revision);
        Assert.True(PerchJson.SameItems(result.Base.Items, again.Items));
        Assert.Null(SyncBase.TryParse(System.Text.Encoding.UTF8.GetBytes("junk")));
    }

    // ---- when to try

    [Fact]
    public void FailuresBackOffFromOneMinuteToHalfAnHour()
    {
        Assert.Equal(TimeSpan.Zero, SyncPolicy.Backoff(0));
        Assert.Equal(TimeSpan.FromMinutes(1), SyncPolicy.Backoff(1));
        Assert.Equal(TimeSpan.FromMinutes(2), SyncPolicy.Backoff(2));
        Assert.Equal(TimeSpan.FromMinutes(16), SyncPolicy.Backoff(5));
        Assert.Equal(TimeSpan.FromMinutes(30), SyncPolicy.Backoff(6));
        Assert.Equal(TimeSpan.FromMinutes(30), SyncPolicy.Backoff(40));
    }
}
