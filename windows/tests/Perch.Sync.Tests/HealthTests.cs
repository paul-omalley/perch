using Perch.Core.Config;
using Perch.Sync.Core;
using Xunit;

namespace Perch.Sync.Tests;

public class HealthTests
{
    private static readonly DateTimeOffset Start = DateTimeOffset.FromUnixTimeSeconds(1_800_000_000);
    private static BatterySample Sample(double hours, int percent, bool charging = false) => new(Start.AddSeconds(hours * 3600), percent, charging);

    [Fact]
    public void BatteryLifeIsEstimatedFromTheLatestRunDown()
    {
        // Charged to 100, then 2 points an hour for 10 hours.
        var samples = Enumerable.Range(0, 11).Select(i => Sample(i, 100 - i * 2)).ToList();
        var e = BatteryTrend.EstimateFrom(samples);
        Assert.NotNull(e);
        Assert.InRange(e!.PercentPerHour, 1.99, 2.01);
        Assert.InRange(e.HoursLeft, 39.9, 40.1);
        Assert.InRange(e.DaysLeft, 40.0 / 24 - 0.01, 40.0 / 24 + 0.01);
        Assert.Contains("about 40 hours", BatteryTrend.Describe(e));
        Assert.Contains("48% a day", BatteryTrend.Describe(e));
    }

    [Fact]
    public void AChargeStartsANewRun()
    {
        var before = Enumerable.Range(0, 6).Select(i => Sample(i, 50 - i * 5));
        var charge = new[] { Sample(6, 30, true), Sample(7, 80, true) };
        var after = Enumerable.Range(8, 9).Select(i => Sample(i, 100 - (i - 8) * 3));
        var all = before.Concat(charge).Concat(after).ToList();
        Assert.Equal(Start.AddSeconds(8 * 3600), BatteryTrend.DischargeRun(all)[0].Date);
        Assert.InRange(BatteryTrend.EstimateFrom(all)!.PercentPerHour, 2.99, 3.01);
    }

    [Fact]
    public void TooLittleDataGivesNoEstimate()
    {
        Assert.Null(BatteryTrend.EstimateFrom(Array.Empty<BatterySample>()));
        Assert.Null(BatteryTrend.EstimateFrom(new[] { Sample(0, 90), Sample(1, 89), Sample(1.5, 89) }));          // under two hours
        Assert.Null(BatteryTrend.EstimateFrom(Enumerable.Range(0, 7).Select(i => Sample(i, 80))));                // not falling
    }

    [Fact]
    public void AReadingIsKeptOnlyWhenItAddsSomething()
    {
        var last = Sample(0, 80);
        Assert.False(BatteryTrend.ShouldKeep(Sample(0.1, 80), last));
        Assert.True(BatteryTrend.ShouldKeep(Sample(0.1, 79), last));
        Assert.True(BatteryTrend.ShouldKeep(Sample(0.6, 80), last));
        Assert.True(BatteryTrend.ShouldKeep(Sample(0.1, 80, true), last));
        Assert.True(BatteryTrend.ShouldKeep(Sample(0, 80), null));
    }

    [Fact]
    public void TheBatteryFileKeepsReadingsInOrderAndIsTheMacsFormat()
    {
        var dir = T.TempDir();
        var store = new BatteryStore(dir);
        Assert.True(store.Record(Sample(0, 90), "mxMaster3S"));
        Assert.False(store.Record(Sample(0.05, 90), "mxMaster3S"));
        Assert.True(store.Record(Sample(1, 88), "mxMaster3S"));
        Assert.Equal(new[] { 90, 88 }, store.Samples("mxMaster3S").Select(s => s.Percent));
        Assert.Empty(store.Samples("other"));
        var text = File.ReadAllText(Path.Combine(dir, "battery-mxMaster3S.jsonl"));
        Assert.StartsWith("{\"charging\":false,\"date\":1800000000,\"percent\":90}", text);
        // A line the Mac wrote reads here.
        File.AppendAllText(Path.Combine(dir, "battery-mxMaster3S.jsonl"), "{\"charging\":true,\"date\":1800010000.5,\"percent\":70}\nnot json\n");
        var last = store.Samples("mxMaster3S").Last();
        Assert.True(last.Charging);
        Assert.Equal(70, last.Percent);
    }

    [Fact]
    public void APollingRateIsReadFromReportGaps()
    {
        // A 1000 Hz mouse moved for a while, then paused, then moved again.
        ulong t = 0;
        var arrivals = new List<ulong>();
        for (var i = 0; i < 400; i++) { t += 1_000_000 + (i % 7 == 0 ? 20_000UL : 0); arrivals.Add(t); }
        t += 400_000_000;                                                                           // a long pause
        for (var i = 0; i < 200; i++) { t += 1_000_000; arrivals.Add(t); }
        var r = PollingStats.Analyse(arrivals);
        Assert.NotNull(r);
        Assert.InRange(r!.Hertz, 985, 1015);
        Assert.True(r.LateShare < 0.01);
        Assert.Null(PollingStats.Analyse(arrivals.Take(20).ToList()));                              // too few to say
    }

    [Fact]
    public void MissedReportsShowAsLateOnes()
    {
        ulong t = 0;
        var arrivals = new List<ulong>();
        for (var i = 0; i < 500; i++) { t += i % 10 == 0 ? 3_000_000UL : 1_000_000UL; arrivals.Add(t); }
        var r = PollingStats.Analyse(arrivals)!;
        Assert.InRange(r.LateShare, 0.08, 0.12);
        Assert.True(r.P99Milliseconds >= 3);
    }

    [Fact]
    public void AKeyThatBouncesIsFlaggedAndHeldKeysAreNot()
    {
        var d = new ChatterDetector(30);
        ulong Ms(double ms) => (ulong)(ms * 1_000_000);
        var events = new (int Key, bool Down, double Time, bool Expected, string Why)[]
        {
            (4, true, 0, false, "first press"), (4, false, 80, false, "release"),
            (4, true, 90, true, "down 10 ms after letting go: a bounce"), (4, true, 120, false, "still down: auto-repeat"),
            (4, false, 300, false, "release"), (4, true, 400, false, "a real second press, 100 ms later"),
            (5, true, 401, false, "a different key straight after"),
        };
        foreach (var e in events) Assert.True(d.Process(e.Key, e.Down, Ms(e.Time)) == e.Expected, e.Why);
    }

    [Fact]
    public void CountsAreKeptPerDayAndTotalled()
    {
        var log = new KeyActivityLog();
        var day1 = DateTimeOffset.FromUnixTimeSeconds(1_800_000_000); var day2 = day1.AddDays(1);
        log.Record(4, false, day1, TimeZoneInfo.Utc); log.Record(4, true, day1, TimeZoneInfo.Utc); log.Record(5, false, day2, TimeZoneInfo.Utc);
        var all = log.Totals();
        Assert.Equal(2, all.Presses[4]); Assert.Equal(1, all.Presses[5]); Assert.Equal(1, all.Chatter[4]);
        Assert.False(log.Totals(1, day2, TimeZoneInfo.Utc).Presses.ContainsKey(4));
        log.Prune(0, day2.AddDays(1), TimeZoneInfo.Utc);
        Assert.Empty(log.Days);
    }

    [Fact]
    public void TheCountsFileIsReadableAndRoundTrips()
    {
        var log = new KeyActivityLog();
        log.Record(4, false, DateTimeOffset.FromUnixTimeSeconds(1_800_000_000), TimeZoneInfo.Utc);
        var text = log.ToJson();
        Assert.Contains("\"4\" : 1", text);
        var back = KeyActivityLog.FromJson(text);
        Assert.Equal(1, back.Totals().Presses[4]);
        Assert.Empty(KeyActivityLog.FromJson("junk").Days);
    }

    [Fact]
    public void HeatFollowsTheKeysOnTheBaseLayer()
    {
        // Layer 0: A, B, a mod-tap with A on tap, and a layer key. Layer 1 is something else.
        var codes = new[] { 0x04, 0x05, 0x2104, 0x5221, 0x1F, 0x20, 0x21, 0x22 };
        Assert.Equal(4, KeyHeat.TapUsage(0x2104));
        Assert.Equal(4, KeyHeat.TapUsage(0x0204));
        Assert.Null(KeyHeat.TapUsage(0x5221));
        var heat = KeyHeat.Heat(new Dictionary<int, int> { [4] = 100, [5] = 25 }, codes, 0, 1, 4);
        Assert.Equal(1.0, heat[0]); Assert.Equal(1.0, heat[2]);                                     // A is on two keys: both share it
        Assert.InRange(heat[1], 0.499, 0.501);
        Assert.False(heat.ContainsKey(3));
        Assert.Equal(new[] { 1 }, KeyHeat.Unused(new Dictionary<int, int> { [4] = 100 }, codes, 0, 1, 4));   // B never pressed; the layer key does not count
    }

    [Fact]
    public void ABitmapKeyboardReportsEachKeyOnItsOwn()
    {
        var d = new KeyEventDecoder();
        Assert.Equal((4, true), d.Decode("k#1", false, 0x04, 1));
        Assert.Equal((4, false), d.Decode("k#1", false, 0x04, 0));
        Assert.Equal(0xE0, d.Decode("k#9", false, 0xE0, 1)!.Value.Usage);                          // a modifier bit
        Assert.Null(d.Decode("k#2", false, 0x01, 1));                                               // rollover marker, not a key
    }

    [Fact]
    public void AKeyArrayIsFollowedBySlot()
    {
        var d = new KeyEventDecoder();
        Assert.Equal((4, true), d.Decode("k#5", true, 0, 0x04));
        Assert.Equal((5, true), d.Decode("k#6", true, 0, 0x05));
        Assert.Equal((4, false), d.Decode("k#5", true, 0, 0));
        Assert.Null(d.Decode("k#5", true, 0, 0));                                                   // already empty: nothing
        Assert.Equal((5, false), d.Decode("k#6", true, 0, 0));
    }

    // ---- checks over the config

    [Fact]
    public void ConfigChecksSayWhatIsSetUp()
    {
        var none = ConfigHealth.Check(new AppConfig(), "istPro");
        Assert.Contains(none, f => f.Title == "No buttons are set up");

        var config = ConfigStore.Decode("{\"bindings\":[{\"trigger\":{\"kind\":\"hidBit\",\"value\":3},\"action\":{\"kind\":\"none\"}},{\"trigger\":{\"kind\":\"hidBit\",\"value\":3},\"action\":{\"kind\":\"none\"}}," +
                                        "{\"trigger\":{\"kind\":\"hidBit\",\"value\":4},\"action\":{\"kind\":\"shortcut\",\"keyCode\":38}}]," +
                                        "\"profiles\":[{\"device\":\"istPro\",\"app\":\"chrome.exe\",\"appName\":\"Chrome\",\"bindings\":[]}]}");
        var findings = ConfigHealth.Check(config, "istPro");
        Assert.Contains(findings, f => f.Tone == FindingTone.Good && f.Title.Contains("set up"));
        Assert.Contains(findings, f => f.Tone == FindingTone.Warning && f.Title.Contains("is set twice"));
        Assert.Contains(findings, f => f.Tone == FindingTone.Warning && f.Title.Contains("only works on the Mac"));
        Assert.Contains(findings, f => f.Title.Contains("Chrome has no buttons set"));
    }
}

public class FriendlyTests
{
    private static readonly DateTimeOffset Now = new(2026, 10, 18, 12, 0, 0, TimeSpan.Zero);

    [Fact]
    public void MomentsReadInPlainWords()
    {
        Assert.Equal("just now", Friendly.Ago(Now.AddSeconds(-10), Now));
        Assert.Equal("5 minutes ago", Friendly.Ago(Now.AddMinutes(-5), Now));
        Assert.Equal("3 hours ago", Friendly.Ago(Now.AddHours(-3), Now));
        Assert.Equal("4 days ago", Friendly.Ago(Now.AddDays(-4), Now));
        Assert.Contains("2026", Friendly.Ago(Now.AddDays(-100), Now));
        Assert.Equal("512 B", Friendly.Size(512));
        Assert.Equal("1.5 KB", Friendly.Size(1536));
        Assert.Equal("2 MB", Friendly.Size(2 * 1024 * 1024));
    }
}
