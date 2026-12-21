using System.Diagnostics;
using Perch.Pointer.Core.Teleprompter;
using Xunit;
using static Perch.Pointer.Tests.Teleprompter.T;

namespace Perch.Pointer.Tests.Teleprompter;

// Ports of the Mac's TeleprompterLayoutTests, TeleprompterPlacementTests (in Windows' top-left coordinates), TeleprompterOpeningTests and
// TeleprompterReloadTrackerTests.
public class TeleprompterLayoutTests
{
    private static readonly ScrollLineMap Map = new(new double[] { 10, 10, 10, 10, 40, 40, 40, 70, 70 }, 100);

    [Fact]
    public void LineMapCollapsesAndInterpolates()
    {
        Assert.Equal(new[] { new ScrollLineMap.Line(0, 10), new ScrollLineMap.Line(4, 40), new ScrollLineMap.Line(7, 70) }, Map.Lines);
        Assert.Equal(9, Map.WordCount); Assert.Equal(100, Map.EndY);
        foreach (var (p, y) in new[] { (0.0, 10.0), (2, 25), (4, 40), (5.5, 55), (7, 70), (8, 85), (9, 100), (-5, 10), (50, 100), (double.NaN, 10), (double.PositiveInfinity, 100), (double.NegativeInfinity, 10) })
            Assert.Equal(y, Map.YAt(p));
        for (var p = 0.0; p <= 9.0; p += 0.25) Assert.True(Math.Abs(Map.PositionAtY(Map.YAt(p)) - p) < 1e-9, "position " + p);
        Assert.Equal(0, Map.PositionAtY(-100)); Assert.Equal(9, Map.PositionAtY(1000)); Assert.Equal(0, Map.PositionAtY(double.NaN));
    }

    [Fact]
    public void EmptyAndOddMapsAreSafe()
    {
        var empty = new ScrollLineMap(Array.Empty<double>(), 0);
        Assert.Empty(empty.Lines); Assert.Equal(0, empty.YAt(3)); Assert.Equal(0, empty.PositionAtY(50)); Assert.Equal(0, ScrollLineMap.Empty.WordCount);
        var odd = new ScrollLineMap(new[] { 10, 5, double.NaN, 30 }, 20);
        Assert.Equal(new[] { new ScrollLineMap.Line(0, 10), new ScrollLineMap.Line(3, 30) }, odd.Lines);
        Assert.Equal(30, odd.EndY); Assert.Equal(30, odd.YAt(4)); Assert.Equal(4, odd.PositionAtY(30));
        var one = new ScrollLineMap(new double[] { 12 }, 40);
        Assert.Equal(26, one.YAt(0.5)); Assert.Equal(0.5, one.PositionAtY(26));
    }

    [Fact]
    public void LongMapIsFast()
    {
        var ys = Enumerable.Range(0, 20_000).Select(i => (double)(i / 8) * 30).ToArray();
        var big = new ScrollLineMap(ys, 20_000 / 8 * 30 + 30);
        var watch = Stopwatch.StartNew(); double total = 0;
        for (var i = 0; i < 20_000; i++) total += big.YAt(i + 0.5) + big.PositionAtY(i * 3);
        Assert.True(total > 0); Assert.True(watch.Elapsed.TotalSeconds < 1);
    }

    private static readonly ScriptBlock[] Blocks =
    {
        H(1, "Welcome"), S("Hello there. This is me!"), D("pause"), S("Are you ready? \"Yes.\" Good"), H(2, "Part two"), S("And now (the end.) Fin"), H(2, "Empty tail"),
    };

    [Fact]
    public void SentencesAndSections()
    {
        Assert.Equal(15, ScriptStats.WordCount(Blocks));
        Assert.Equal(new[] { 0, 2, 5, 8, 9, 10, 14 }, ScriptNavigation.SentenceStarts(Blocks));
        Assert.Empty(ScriptNavigation.SentenceStarts(Array.Empty<ScriptBlock>()));
        Assert.Empty(ScriptNavigation.SentenceStarts(new[] { D("x"), H(1, "y") }));
        Assert.Equal(new[] { new ScriptNavigation.Section("Welcome", 1, 0), new ScriptNavigation.Section("Part two", 2, 10), new ScriptNavigation.Section("Empty tail", 2, 15) }, ScriptNavigation.Sections(Blocks));
    }

    [Fact]
    public void JumpsForwardAndBack()
    {
        var stops = new[] { 0, 2, 5, 8, 9, 10, 14 };
        double T(double from, int steps, int count = 15) => ScriptNavigation.Target(from, stops, steps, count);
        Assert.Equal(2, T(0, 1)); Assert.Equal(5, T(2.5, 1)); Assert.Equal(8, T(2, 2)); Assert.Equal(14, T(1, 100)); Assert.Equal(14.5, T(14.5, 1));
        Assert.Equal(5, T(6.5, -1)); Assert.Equal(2, T(5, -1)); Assert.Equal(2, T(5.4, -1)); Assert.Equal(2, T(6.5, -2)); Assert.Equal(0, T(6.5, -50)); Assert.Equal(0, T(0.5, -1));
        Assert.Equal(3, ScriptNavigation.Target(3, Array.Empty<int>(), 1, 10));
        Assert.Equal(0, ScriptNavigation.Target(3, Array.Empty<int>(), -1, 10));
        Assert.Equal(3, ScriptNavigation.Target(3, new[] { 0, 5 }, 0, 10));
        Assert.Equal(5, ScriptNavigation.Target(double.NaN, new[] { 0, 5 }, 1, 10));
        Assert.Equal(5, ScriptNavigation.Target(99, new[] { 0, 5 }, -1, 10));
        Assert.Equal(5, ScriptNavigation.Target(0, new[] { 0, 5 }, int.MaxValue, 10));
        Assert.Equal(0, ScriptNavigation.Target(9, new[] { 0, 5 }, int.MinValue, 10));
    }

    [Fact]
    public void CountdownClockProgressAndSaving()
    {
        Assert.Equal(3, TeleprompterCountdown.Value(0)); Assert.Equal(3, TeleprompterCountdown.Value(0.99)); Assert.Equal(2, TeleprompterCountdown.Value(1));
        Assert.Equal(1, TeleprompterCountdown.Value(2.5)); Assert.Null(TeleprompterCountdown.Value(3)); Assert.Null(TeleprompterCountdown.Value(1000));
        Assert.Equal(3, TeleprompterCountdown.Value(-1)); Assert.Null(TeleprompterCountdown.Value(double.NaN));
        Assert.Equal(0, FrameClock.Delta(null, 100)); Assert.True(Math.Abs(FrameClock.Delta(100, 100.016) - 0.016) < 1e-9);
        Assert.Equal(0.25, FrameClock.Delta(100, 160)); Assert.Equal(0, FrameClock.Delta(100, 99)); Assert.Equal(0, FrameClock.Delta(double.NaN, 1)); Assert.Equal(0, FrameClock.Delta(1, double.PositiveInfinity));
        Assert.Equal(new TeleprompterProgress(0.5, 30, 30), TeleprompterProgress.Of(75, 150, 60));
        Assert.Equal(new TeleprompterProgress(0, 0, 0), TeleprompterProgress.Of(3, 0, 0));
        Assert.Equal(new TeleprompterProgress(0, 0, 0), TeleprompterProgress.Of(double.NaN, 10, double.PositiveInfinity));
        var past = TeleprompterProgress.Of(20, 10, 40); Assert.True(past.Fraction == 1 && past.Remaining == 0);
        foreach (var (s, text) in new[] { (0.0, "0:00"), (59.6, "1:00"), (125, "2:05"), (3725, "1:02:05"), (-5, "0:00"), (double.NaN, "0:00") }) Assert.Equal(text, TeleprompterProgress.Clock(s));
        var blocks = new[] { H(1, "Intro"), S("one two  three"), D("pause"), S("four five") };
        foreach (var wpm in new[] { -5, 0, 60, 150, 300 }) Assert.Equal(ScriptStats.Seconds(blocks, wpm), TeleprompterProgress.TotalSeconds(ScriptStats.WordCount(blocks), wpm));
        Assert.Equal(60, TeleprompterProgress.TotalSeconds(150, 150)); Assert.Equal(0, TeleprompterProgress.TotalSeconds(0, 150)); Assert.Equal(0, TeleprompterProgress.TotalSeconds(-3, 150));
        var saver = new PositionSaveDebounce(0, 0);
        Assert.False(saver.ShouldSave(0, 100)); Assert.False(saver.ShouldSave(3, 1)); Assert.True(saver.ShouldSave(3, 5));
        Assert.False(saver.ShouldSave(4, 6)); Assert.True(saver.ShouldSave(4, 10.5));
        saver.MarkSaved(9, 11);
        Assert.False(saver.ShouldSave(9, 30)); Assert.False(saver.ShouldSave(double.NaN, 40));
    }

    [Fact]
    public void RawAndCleanedBlocks()
    {
        var r = TeleprompterBlocks.Blocks("---\ntitle: Talk\n---\n\nFirst  [[line]]\nstill first\n\n\n#tag second\n", true, new CleanerOptions());
        Assert.Null(r.Title);
        Assert.Equal(new[] { S("--- title: Talk ---"), S("First [[line]] still first"), S("#tag second") }, r.Blocks);
        Assert.Empty(TeleprompterBlocks.Blocks(" \n\n ", true, new CleanerOptions()).Blocks);
        const string raw = "---\ntitle: Talk\n---\nHello [pause] world";
        var c = TeleprompterBlocks.Blocks(raw, false, new CleanerOptions());
        Assert.Equal(ScriptCleaner.Clean(raw, new CleanerOptions()).Blocks, c.Blocks);
        Assert.Equal("Talk", c.Title);
    }

    // ---- placement (top-left origin: the Mac's top edge, maxY there, is Y here)

    private static readonly Frame Laptop = new(0, 0, 1512, 957);
    private static readonly Frame External = new(1512, -200, 2560, 1415);

    private static bool Contains(Frame outer, Frame inner) => inner.X >= outer.X && inner.Y >= outer.Y && inner.Right <= outer.Right && inner.Bottom <= outer.Bottom;

    [Fact]
    public void Placement()
    {
        Assert.Equal(new Frame(406, 0, 700, 300), TeleprompterPlacement.TopCentre(700, 300, Laptop));
        Assert.Equal(Laptop, TeleprompterPlacement.TopCentre(4000, 3000, Laptop));
        var snapped = TeleprompterPlacement.DefaultFrame(Laptop, true);
        Assert.True(snapped.Width == 720 && snapped.Height == 320 && snapped.Y == Laptop.Y && snapped.MidX == Laptop.MidX);
        var free = TeleprompterPlacement.DefaultFrame(Laptop, false);
        Assert.True(free.Width == 720 && free.MidX == Laptop.MidX && free.Y > Laptop.Y && Contains(Laptop, free));
        Assert.Equal(new Frame(912, 657, 600, 300), TeleprompterPlacement.Clamp(new Frame(1400, 900, 600, 300), Laptop));
        var inside = new Frame(100, 100, 600, 300);
        Assert.Equal(inside, TeleprompterPlacement.Clamp(inside, Laptop));
        Assert.Equal(Laptop, TeleprompterPlacement.Clamp(new Frame(-50, -50, 5000, 5000), Laptop));
        var tiny = TeleprompterPlacement.Clamp(new Frame(10, 10, 20, 20), Laptop);
        Assert.True(tiny.Width == 240 && tiny.Height == 120);
        var visibles = new[] { Laptop, External };
        Assert.Equal(1, TeleprompterPlacement.BestDisplay(new Frame(1400, 100, 600, 300), visibles));
        Assert.Equal(0, TeleprompterPlacement.BestDisplay(new Frame(1200, 100, 600, 300), visibles));
        Assert.Null(TeleprompterPlacement.BestDisplay(new Frame(9000, 100, 600, 300), visibles));
        Assert.Null(TeleprompterPlacement.BestDisplay(new Frame(0, 0, 0, 0), Array.Empty<Frame>()));
        var saved = new Frame(200, 300, 800, 260);
        Assert.Equal(saved, TeleprompterPlacement.Restore(saved, Laptop, false));
        Assert.Equal(new Frame(356, 0, 800, 260), TeleprompterPlacement.Restore(saved, Laptop, true));
        Assert.True(Contains(Laptop, TeleprompterPlacement.Restore(new Frame(1000, 800, 2000, 500), Laptop, false)));
        Assert.Equal(TeleprompterPlacement.DefaultFrame(Laptop, false), TeleprompterPlacement.Restore(null, Laptop, false));
        Assert.Equal(TeleprompterPlacement.DefaultFrame(Laptop, true), TeleprompterPlacement.Restore(new Frame(double.NaN, 0, 100, 100), Laptop, true));
        Assert.Equal(TeleprompterPlacement.DefaultFrame(Laptop, false), TeleprompterPlacement.Restore(new Frame(0, 0, -10, 0), Laptop, false));
        var f = new Frame(12.5, -300, 800, 260);
        Assert.Equal(f, TeleprompterPlacement.Decode(TeleprompterPlacement.Encode(f)));
        Assert.Null(TeleprompterPlacement.Decode("nonsense")); Assert.Null(TeleprompterPlacement.Decode("1,2,3")); Assert.Null(TeleprompterPlacement.Decode("1,2,nan,4"));
    }

    // ---- opening and saving

    [Fact]
    public void EveryWayInSharesOneCapOfAMegabyteOfUtf8()
    {
        Assert.Equal(1_000_000, ScriptLimits.MaximumTextBytes);
        Assert.Equal(ScriptLimits.MaximumTextBytes, TeleprompterAutomation.TextLimitBytes);
        Assert.Null(ScriptLimits.Problem(new string('a', 1_000_000)));
        Assert.Equal(ScriptLimits.TooLongMessage, ScriptLimits.Problem(new string('a', 1_000_001)));
        Assert.Null(ScriptLimits.Problem(new string('\u00E9', 500_000)));
        Assert.NotNull(ScriptLimits.Problem(new string('\u00E9', 500_000) + "a"));
        Assert.Equal("That script is too long to load (the limit is 1 MB of text)", ScriptLimits.TooLongMessage);
        Assert.Equal(ScriptLimits.TooLongMessage, ImportException.MessageFor(ImportError.TooLong));
    }

    [Fact]
    public void ABuiltScriptHoldsEverythingOnceAndTitlesComeFromTheNote()
    {
        const string raw = "# One\n\nHello there. How are you?\n\n# Two\n\nFine thanks.";
        var built = BuiltScript.Build(raw, false, new CleanerOptions());
        var blocks = TeleprompterBlocks.Blocks(raw, false, new CleanerOptions()).Blocks;
        Assert.Equal(blocks, built.Blocks);
        Assert.Equal(ScriptStats.SpokenWords(blocks), built.SpokenWords);
        Assert.Equal(built.SpokenWords.Count, built.WordCount);
        Assert.Equal(ScriptNavigation.SentenceStarts(blocks), built.SentenceStops);
        Assert.Equal(ScriptNavigation.ParagraphStarts(blocks), built.ParagraphStops);
        Assert.Equal(ScriptNavigation.Sections(blocks), built.Sections);
        Assert.True(BuiltScript.Empty.WordCount == 0 && BuiltScript.Empty.Blocks.Count == 0);
        Assert.Equal("My talk", BuiltScript.TitleFor("---\ntitle: My talk\n---\nHello", new CleanerOptions()));
        Assert.Equal("one two three four five six", BuiltScript.TitleFor("one two three four five six seven", new CleanerOptions()));
        Assert.Equal("Untitled script", BuiltScript.TitleFor("   ", new CleanerOptions()));
    }

    private static StoredScript Stored(string title, double opened, string? path = null) =>
        new() { Title = title, Raw = "words", SourcePath = path, LastOpened = DateTimeOffset.FromUnixTimeSeconds((long)opened) };

    [Fact]
    public void WhichScriptAnOpenMeans()
    {
        StoredScript a = Stored("Keynote", 10, "/Users/p/a.md"), b = Stored("Workshop", 20);
        Assert.Equal(b, ScriptOpening.Choose(ScriptOpening.Pick.MostRecent, new[] { b, a }).Script);
        Assert.Equal("not-found", ScriptOpening.Choose(ScriptOpening.Pick.MostRecent, Array.Empty<StoredScript>()).Problem!.Code);
        Assert.Equal(a, ScriptOpening.Choose(ScriptOpening.Pick.ById(a.Id), new[] { b, a }).Script);
        Assert.Equal("not-found", ScriptOpening.Choose(ScriptOpening.Pick.ById(Guid.NewGuid().ToString()), new[] { b, a }).Problem!.Code);
        Assert.Equal(b, ScriptOpening.Choose(ScriptOpening.Pick.Matching("work", null), new[] { b, a }).Script);
        Assert.Equal("not-found", ScriptOpening.Choose(ScriptOpening.Pick.Matching("nothing", null), new[] { b, a }).Problem!.Code);
        Assert.Equal(a, ScriptOpening.Existing("/Users/p/a.md", new[] { b, a }));
        Assert.Null(ScriptOpening.Existing("/Users/p/other.md", new[] { b, a }));
    }

    [Fact]
    public void ASourcedScriptIsReadAgainOnlyWhenItsFileChanged()
    {
        var when = DateTimeOffset.FromUnixTimeSeconds(1_000);
        var s = new StoredScript { Title = "T", Raw = "r", SourcePath = "/a.md", SourceModified = when };
        Assert.Equal(ScriptOpening.SourceCheck.Current, ScriptOpening.Check(s, when, true));
        Assert.Equal(ScriptOpening.SourceCheck.Reload, ScriptOpening.Check(s, when.AddSeconds(5), true));
        Assert.Equal(ScriptOpening.SourceCheck.Current, ScriptOpening.Check(s, when.AddSeconds(5), false));
        Assert.Equal(ScriptOpening.SourceCheck.Missing, ScriptOpening.Check(s, null, true));
        Assert.Equal(ScriptOpening.SourceCheck.Current, ScriptOpening.Check(s with { SourcePath = null }, null, true));
    }

    [Fact]
    public void Tickets()
    {
        var tracker = new ReloadTracker();
        var open = tracker.Begin("");
        Assert.True(tracker.IsLatest(open));
        var next = tracker.Begin("");
        Assert.True(!tracker.IsLatest(open) && tracker.IsLatest(next));
        tracker.Invalidate();
        Assert.False(tracker.IsLatest(next));
        var t = new ReloadTracker();
        var first = t.Begin("a"); var second = t.Begin("b");
        Assert.False(t.Accepts(first, "b")); Assert.True(t.Accepts(second, "b"));
        var same = new ReloadTracker(); var s1 = same.Begin("a"); var s2 = same.Begin("a");
        Assert.False(same.Accepts(s1, "a")); Assert.True(same.Accepts(s2, "a"));
        var inv = new ReloadTracker(); var ticket = inv.Begin("a"); inv.Invalidate(); Assert.False(inv.Accepts(ticket, "a"));
        var other = new ReloadTracker(); var o = other.Begin("a");
        Assert.False(other.Accepts(o, "b")); Assert.False(other.Accepts(o, null));
        var one = new ReloadTracker(); var two = new ReloadTracker();
        var ours = one.Begin("a"); two.Begin("a"); two.Begin("a");
        Assert.True(one.Accepts(ours, "a"));
    }

    private static StoredScript Sv(string id, double position) => new() { Id = id, Title = "T", Raw = "r", Position = position, LastOpened = DateTimeOffset.FromUnixTimeSeconds(0) };

    [Fact]
    public void TheCoalescingWriterKeepsTheOrder()
    {
        string a = Guid.NewGuid().ToString(), b = Guid.NewGuid().ToString();
        var w = new PendingLibraryWrites();
        bool first = w.Save(Sv(a, 1)), second = w.Save(Sv(b, 1)), third = w.Save(Sv(a, 2));
        Assert.True(first && !second && !third);
        Assert.Equal(new PendingLibraryWrites.Write[] { new PendingLibraryWrites.SaveWrite(Sv(a, 2)), new PendingLibraryWrites.SaveWrite(Sv(b, 1)) }, w.Take());
        Assert.Empty(w.Take());
        Assert.True(w.Save(Sv(a, 3)));
        w.Take();
        w.Save(Sv(a, 1)); w.Save(Sv(b, 1)); w.Delete(a);
        Assert.Equal(new PendingLibraryWrites.Write[] { new PendingLibraryWrites.SaveWrite(Sv(b, 1)), new PendingLibraryWrites.DeleteWrite(a) }, w.Take());
        w.Delete(b); w.Save(Sv(b, 5));
        Assert.Equal(new PendingLibraryWrites.Write[] { new PendingLibraryWrites.DeleteWrite(b), new PendingLibraryWrites.SaveWrite(Sv(b, 5)) }, w.Take());
    }

    [Fact]
    public void TheSavedPlaceAndSmallRulings()
    {
        Assert.Equal("At the top", TeleprompterPageText.Place(0, 100));
        Assert.Equal("Resume at 42%", TeleprompterPageText.Place(42, 100));
        Assert.Equal("Resume at 1%", TeleprompterPageText.Place(0.4, 100));
        Assert.Equal("Resume at 99%", TeleprompterPageText.Place(99.9, 100));
        Assert.Equal("At the end", TeleprompterPageText.Place(100, 100));
        Assert.Equal("Nothing to read", TeleprompterPageText.Place(5, 0));
        Assert.Equal("At the top", TeleprompterPageText.Place(double.NaN, 10));
        var run = new TeleprompterRun(TeleprompterMode.Pace); run.LoadScript(40); run.Play();
        run.Seek(TeleprompterRun.Top, 100);
        Assert.True(run.Position == 0 && run.IsRunning && run.Mode == TeleprompterMode.Pace);
        run.Seek(TeleprompterRun.End(100), 100);
        Assert.Equal(100, run.Position);
        Assert.False(new TeleprompterSettings().SnapToTop);
        Assert.Equal("Download a speech model first (Teleprompter settings, Voice).", VoiceFollowCore.NeedsModelFlash);
    }
}
