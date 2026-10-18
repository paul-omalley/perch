using Perch.Sync.Core;
using Xunit;

namespace Perch.Sync.Tests;

public class KeyUseTests
{
    private static ulong Ms(double ms) => (ulong)(ms * 1_000_000);
    private static readonly DateTimeOffset Day1 = new(2027, 1, 15, 9, 0, 0, TimeSpan.Zero);

    private static void Tap(KeyUseCounter c, int usage, double downMs, double upMs, DateTimeOffset? day = null)
    {
        c.Feed(usage, true, Ms(downMs), day ?? Day1, TimeZoneInfo.Utc);
        c.Feed(usage, false, Ms(upMs), day ?? Day1, TimeZoneInfo.Utc);
    }

    [Fact]
    public void AKeyDownIsOnePress_AndHoldingDoesNotCountAgain()
    {
        var c = new KeyUseCounter();
        c.Feed(4, true, Ms(0), Day1, TimeZoneInfo.Utc);
        c.Feed(4, true, Ms(500), Day1, TimeZoneInfo.Utc);            // auto-repeat
        c.Feed(4, true, Ms(530), Day1, TimeZoneInfo.Utc);
        c.Feed(4, false, Ms(900), Day1, TimeZoneInfo.Utc);
        Assert.Equal(1, c.Log.Totals().Presses[4]);
        Assert.Empty(c.Log.Totals().Chatter);
        Assert.True(c.Dirty);
    }

    [Fact]
    public void ABounceWithin30MillisecondsIsChatterAndTheNextIsNot()
    {
        var c = new KeyUseCounter();
        Tap(c, 4, 0, 80);
        c.Feed(4, true, Ms(80 + 29), Day1, TimeZoneInfo.Utc);      // 29 ms after letting go: a bounce
        c.Feed(4, false, Ms(200), Day1, TimeZoneInfo.Utc);
        c.Feed(4, true, Ms(200 + 31), Day1, TimeZoneInfo.Utc);     // 31 ms: a real press
        var t = c.Log.Totals();
        Assert.Equal(3, t.Presses[4]);
        Assert.Equal(1, t.Chatter[4]);
    }

    [Fact]
    public void SeparateKeysDoNotInterfere()
    {
        var c = new KeyUseCounter();
        Tap(c, 4, 0, 50);
        Tap(c, 5, 55, 100);                                          // B straight after A's release: not a bounce of A
        c.Feed(4, true, Ms(60), Day1, TimeZoneInfo.Utc);              // A again 10 ms after its own release: a bounce
        var t = c.Log.Totals();
        Assert.Equal(2, t.Presses[4]); Assert.Equal(1, t.Presses[5]);
        Assert.Equal(1, t.Chatter[4]); Assert.False(t.Chatter.ContainsKey(5));
    }

    [Fact]
    public void NonKeysAreIgnoredAndModifiersAreCounted()
    {
        var c = new KeyUseCounter();
        c.Feed(0x01, true, Ms(0), Day1, TimeZoneInfo.Utc);           // rollover marker
        c.Feed(0, true, Ms(1), Day1, TimeZoneInfo.Utc);
        c.Feed(0xE1, true, Ms(2), Day1, TimeZoneInfo.Utc);           // left shift
        var t = c.Log.Totals();
        Assert.Single(t.Presses);
        Assert.Equal(1, t.Presses[0xE1]);
    }

    [Fact]
    public void CountsAreKeptPerDayAndOnlyTheDay()
    {
        var c = new KeyUseCounter();
        Tap(c, 4, 0, 50, Day1);
        Tap(c, 4, 1000, 1050, Day1.AddDays(1));
        Assert.Equal(new[] { "2027-01-15", "2027-01-16" }, c.Log.Days.Keys.OrderBy(k => k, StringComparer.Ordinal));
        Assert.Equal(1, c.Log.Days["2027-01-16"].Presses[4]);
        Assert.Equal(1, c.Log.Totals(1, Day1.AddDays(1), TimeZoneInfo.Utc).Presses[4]);
        // What is saved holds no order and no time of day.
        var json = c.Log.ToJson();
        Assert.DoesNotContain("T09", json);
        Assert.DoesNotContain(":00:00", json);
    }

    [Fact]
    public void TheStoreSavesPrunesAndReloads()
    {
        var folder = T.TempDir();
        var store = new KeyActivityStore(folder);
        var c = new KeyUseCounter();
        Tap(c, 4, 0, 50, Day1.AddDays(-200));                       // older than 120 days
        Tap(c, 5, 100, 150, Day1);
        Assert.True(store.Save("kbd-4f57-4110", c.Log, Day1, TimeZoneInfo.Utc));
        Assert.True(File.Exists(Path.Combine(folder, "keys-kbd-4f57-4110.json")));
        var back = store.Load("kbd-4f57-4110");
        Assert.Single(back.Days);
        Assert.Equal(1, back.Totals().Presses[5]);
        Assert.Empty(store.Load("kbd-other").Days);
        File.WriteAllText(store.FileFor("kbd-bad"), "{{ not json");
        Assert.Empty(store.Load("kbd-bad").Days);                    // damaged: starts again, never a crash
        store.Delete("kbd-4f57-4110");
        Assert.Empty(store.Load("kbd-4f57-4110").Days);
    }

    [Fact]
    public void ResettingForgetsEverythingAndMarksItForSaving()
    {
        var c = new KeyUseCounter();
        Tap(c, 4, 0, 50);
        c.Dirty = false;
        c.Reset();
        Assert.Empty(c.Log.Days);
        Assert.True(c.Dirty);
    }

    [Fact]
    public void TheReportRateCollectorKeepsOnlyTimesAndSeparatesMice()
    {
        var c = new PollingCollector();
        ulong t = 0;
        for (var i = 0; i < 200; i++) { t += 1_000_000; c.Add("istPro", t); }
        for (var i = 0; i < 10; i++) c.Add(null, t + (ulong)i * 8_000_000);
        Assert.Equal(210, c.EventsHeard);
        var results = c.Results();
        Assert.Equal("istPro", results[0].Kind);
        Assert.InRange(results[0].Result!.Hertz, 990, 1010);
        Assert.Equal("", results[1].Kind);
        Assert.Null(results[1].Result);                              // too few to say
        Assert.Equal(0, new PollingCollector().EventsHeard);
        var capped = new PollingCollector(5);
        for (var i = 0; i < 20; i++) capped.Add("a", (ulong)i);
        Assert.Equal(5, capped.Results()[0].Reports);
    }
}
