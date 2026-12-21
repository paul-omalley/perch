using System.Diagnostics;
using Perch.Pointer.Core.Teleprompter;
using Xunit;

namespace Perch.Pointer.Tests.Teleprompter;

// A port of the Mac's TeleprompterLibraryTests.swift. Every test works in its own temporary folder.
public class TeleprompterLibraryTests
{
    private static void WithLibrary(Action<ScriptLibrary, string> body)
    {
        var dir = Path.Combine(Path.GetTempPath(), "perch-teleprompter-library-" + Guid.NewGuid());
        try { body(new ScriptLibrary(dir), dir); }
        finally { try { Directory.Delete(dir, true); } catch (IOException) { } catch (UnauthorizedAccessException) { } }
    }

    private static DateTimeOffset At(double seconds) => DateTimeOffset.FromUnixTimeMilliseconds((long)Math.Round(seconds * 1000));
    private static string NewId() => Guid.NewGuid().ToString().ToUpperInvariant();

    private static StoredScript Script(string? id = null, string title = "Talk", string raw = "Hello there", string? sourcePath = null, DateTimeOffset? sourceModified = null,
        bool useRaw = false, double position = 0, bool pinned = false, DateTimeOffset? lastOpened = null) =>
        new() { Id = id ?? NewId(), Title = title, Raw = raw, SourcePath = sourcePath, SourceModified = sourceModified, UseRaw = useRaw, Position = position, Pinned = pinned, LastOpened = lastOpened ?? At(1_800_000_000) };

    private static string[] Words(string text) => text.Split(' ');

    [Fact]
    public void SaveListLoadDelete() => WithLibrary((library, dir) =>
    {
        Assert.Empty(library.List());
        var older = Script(title: "Older", raw: "one two three", lastOpened: At(1_800_000_000));
        var newer = Script(title: "Newer", raw: "four five six", sourcePath: "/tmp/talk.md", sourceModified: At(1_800_000_123.5), useRaw: true, position: 12.5, pinned: true, lastOpened: At(1_800_086_400.25));
        library.Save(older); library.Save(newer);
        Assert.True(File.Exists(Path.Combine(dir, older.Id + ".json")));
        Assert.Equal(new[] { newer, older }, library.List());
        Assert.Equal(newer, library.Load(newer.Id));
        library.Save(older with { Position = 7 });
        Assert.Equal(2, library.List().Count);
        Assert.Equal(7, library.Load(older.Id)!.Position);
        library.Delete(older.Id);
        Assert.Null(library.Load(older.Id));
        Assert.Equal(new[] { newer }, library.List());
        library.Delete(older.Id); library.Delete(NewId());
        Assert.Null(library.Load(NewId()));
        Assert.Equal(new[] { newer }, library.List());
    });

    [Fact]
    public void TwoScriptsWithTheSameTitleAreBothKeptAndTiesAreStable() => WithLibrary((library, _) =>
    {
        var a = Script(title: "Keynote", raw: "first version"); var b = Script(title: "Keynote", raw: "second version");
        library.Save(a); library.Save(b);
        Assert.Equal(new HashSet<string> { a.Id, b.Id }, library.List().Select(s => s.Id).ToHashSet());
        Assert.Equal("first version", library.Load(a.Id)!.Raw);
        Assert.Equal("second version", library.Load(b.Id)!.Raw);
    });

    [Fact]
    public void ListIsNewestFirstWithAStableOrderForTies() => WithLibrary((library, _) =>
    {
        var same = At(1_800_000_000);
        var a = Script("00000000-0000-0000-0000-00000000000A", "A", lastOpened: same);
        var b = Script("00000000-0000-0000-0000-00000000000B", "B", lastOpened: same);
        var c = Script("00000000-0000-0000-0000-00000000000C", "C", lastOpened: same.AddSeconds(5));
        foreach (var s in new[] { b, c, a }) library.Save(s);
        Assert.Equal(new[] { "C", "A", "B" }, library.List().Select(s => s.Title));
    });

    [Fact]
    public void CorruptFileIsSkippedAndNeverDeleted() => WithLibrary((library, dir) =>
    {
        var good = Script(title: "Good");
        library.Save(good);
        var junk = new (string Name, string Data)[]
        {
            ("not-json", "this is not json"), ("empty", ""), ("truncated", $"{{\"id\":\"{NewId()}\",\"title\":\"Half writ"),
            ("no-id", "{\"title\":\"No id\",\"raw\":\"x\"}"), ("array", "[1,2,3]"), ("wrong-title-type", $"{{\"id\":\"{NewId()}\",\"title\":42}}"),
            ("bad-id", "{\"id\":\"../escape\",\"title\":\"Crafted\"}"), ("mismatch", $"{{\"id\":\"{NewId()}\",\"title\":\"Wrong file name\"}}"),
        };
        foreach (var (name, data) in junk) File.WriteAllText(Path.Combine(dir, name + ".json"), data);
        File.WriteAllText(Path.Combine(dir, "notes.txt"), "ignored");
        Assert.Equal(new[] { good }, library.List());
        Assert.Null(library.Load("not-json"));
        library.PruneRecents(DateTimeOffset.MaxValue);
        foreach (var (name, _) in junk) Assert.True(File.Exists(Path.Combine(dir, name + ".json")));
        Assert.True(File.Exists(Path.Combine(dir, "notes.txt")));
    });

    [Fact]
    public void IdsCannotEscapeTheFolder() => WithLibrary((library, dir) =>
    {
        Directory.CreateDirectory(dir);
        var outside = Path.Combine(Path.GetDirectoryName(dir)!, "escape-" + Guid.NewGuid() + ".json");
        File.WriteAllText(outside, "{\"id\":\"x\"}");
        try
        {
            var stem = Path.GetFileNameWithoutExtension(outside);
            foreach (var bad in new[] { "", "..", "../" + stem, "a/b", "a\\b", "/etc/passwd", "not-a-uuid", NewId() + "/..", NewId() + ".json", " " + NewId(), NewId() + "\n" })
            {
                Assert.False(ScriptLibrary.IsValidId(bad));
                Assert.Throws<ScriptLibraryException>(() => library.Save(Script(bad)));
                Assert.Null(library.Load(bad));
                library.Delete(bad);
            }
            Assert.True(File.Exists(outside));
            Assert.True(ScriptLibrary.IsValidId(NewId()));
            Assert.True(ScriptLibrary.IsValidId(NewId().ToLowerInvariant()));
            Assert.Empty(library.List());
        }
        finally { File.Delete(outside); }
    });

    [Fact]
    public void MinimalAndNewerFilesStillOpen() => WithLibrary((library, dir) =>
    {
        var id = NewId();
        Directory.CreateDirectory(dir);
        File.WriteAllText(Path.Combine(dir, id + ".json"), $"{{\"id\":\"{id}\",\"title\":\"From a newer build\",\"schemaVersion\":9,\"futureThing\":{{\"a\":[1,2]}},\n \"lastOpened\":\"2026-12-01T10:00:00Z\"}}");
        var loaded = library.Load(id)!;
        Assert.Equal("From a newer build", loaded.Title);
        Assert.Equal("", loaded.Raw);
        Assert.Null(loaded.SourcePath);
        Assert.Null(loaded.SourceModified);
        Assert.False(loaded.UseRaw);
        Assert.Equal(0, loaded.Position);
        Assert.False(loaded.Pinned);
        Assert.Equal(At(1_796_119_200), loaded.LastOpened);
        Assert.Single(library.List());
    });

    [Fact]
    public void DatesAreWrittenAsIso8601AndOddValuesFallBackToDefaults()
    {
        var text = Script(sourceModified: At(1_800_000_000.5), lastOpened: At(1_800_000_000)).ToJson();
        Assert.Contains("2027-01-15T08:00:00.500Z", text);
        Assert.Contains("2027-01-15T08:00:00.000Z", text);
        var id = NewId();
        var loaded = StoredScript.FromJson($"{{\"id\":\"{id}\",\"position\":\"far\",\"useRaw\":3,\"sourceModified\":\"yesterday\"}}")!;
        Assert.Equal(0, loaded.Position);
        Assert.False(loaded.Pinned);
        Assert.False(loaded.UseRaw);
        Assert.Null(loaded.SourceModified);
        Assert.Null(loaded.SourcePath);
        foreach (var bad in new[] { "\"pinned\":\"yes\"", "\"pinned\":{\"v\":2}", "\"sourcePath\":7", "\"sourcePath\":{\"p\":\"/x\"}" })
            Assert.True(StoredScript.FromJson($"{{\"id\":\"{id}\",{bad}}}")!.Pinned, bad + " should decode as protected");
        var nulls = StoredScript.FromJson($"{{\"id\":\"{id}\",\"pinned\":null,\"sourcePath\":null}}")!;
        Assert.True(!nulls.Pinned && nulls.SourcePath == null);
        Assert.Equal(0, StoredScript.FromJson($"{{\"id\":\"{id}\",\"position\":-4}}")!.Position);
    }

    [Fact]
    public void ARoundTripKeepsEverything()
    {
        var s = Script(sourcePath: "C:\\Talks\\talk.md", sourceModified: At(1_800_000_000.25), useRaw: true, position: 3.5, pinned: true, lastOpened: At(1_800_000_001.75));
        Assert.Equal(s, StoredScript.FromJson(s.ToJson()));
    }

    [Fact]
    public void RecentsPrunedAfter30DaysUnlessPinnedOrSourced() => WithLibrary((library, _) =>
    {
        var now = At(1_800_000_000);
        var day = TimeSpan.FromDays(1);
        var stale = Script(title: "stale", lastOpened: now - 31 * day);
        var pinned = Script(title: "pinned", pinned: true, lastOpened: now - 90 * day);
        var sourced = Script(title: "sourced", sourcePath: "/tmp/talk.md", lastOpened: now - 90 * day);
        var fresh = Script(title: "fresh", lastOpened: now - 29 * day);
        var boundary = Script(title: "boundary", lastOpened: now - 30 * day);
        foreach (var s in new[] { stale, pinned, sourced, fresh, boundary }) library.Save(s);
        library.PruneRecents(now);
        Assert.Equal(new HashSet<string> { "pinned", "sourced", "fresh", "boundary" }, library.List().Select(s => s.Title).ToHashSet());
        Assert.Null(library.Load(stale.Id));
        library.PruneRecents(now + 2 * day);
        Assert.Equal(new HashSet<string> { "pinned", "sourced" }, library.List().Select(s => s.Title).ToHashSet());
    });

    [Fact]
    public void PruneNeverDeletesAFileWhosePinnedOrSourceKeyWasUnreadable() => WithLibrary((library, dir) =>
    {
        Directory.CreateDirectory(dir);
        var now = At(1_800_000_000);
        var ids = new List<string>();
        foreach (var field in new[] { "\"pinned\":{\"v\":2}", "\"pinned\":\"yes\"", "\"sourcePath\":7", "\"sourcePath\":[\"/x\"]" })
        {
            var id = NewId(); ids.Add(id);
            File.WriteAllText(Path.Combine(dir, id + ".json"), $"{{\"id\":\"{id}\",\"raw\":\"keep me\",{field},\"lastOpened\":\"2026-01-01T00:00:00Z\"}}");
        }
        var plain = NewId();
        File.WriteAllText(Path.Combine(dir, plain + ".json"), $"{{\"id\":\"{plain}\",\"lastOpened\":\"2026-01-01T00:00:00Z\"}}");
        library.PruneRecents(now);
        foreach (var id in ids) Assert.True(File.Exists(Path.Combine(dir, id + ".json")));
        Assert.False(File.Exists(Path.Combine(dir, plain + ".json")));
        library.Save(library.Load(ids[0])! with { Title = "Renamed" });
        library.PruneRecents(now + TimeSpan.FromDays(400));
        Assert.True(library.Load(ids[0])!.Pinned);
    });

    [Fact]
    public void NeedsReloadOnlyWhenTheFileChanged()
    {
        var saved = At(1_800_000_000);
        var sourced = Script(sourcePath: "/tmp/talk.md", sourceModified: saved);
        Assert.True(ScriptLibrary.NeedsReload(sourced, saved.AddSeconds(1)));
        Assert.False(ScriptLibrary.NeedsReload(sourced, saved));
        Assert.False(ScriptLibrary.NeedsReload(sourced, saved.AddTicks(4000)));
        Assert.True(ScriptLibrary.NeedsReload(sourced, saved.AddSeconds(-60)));
        Assert.True(ScriptLibrary.NeedsReload(sourced, saved.AddMilliseconds(-10)));
        Assert.False(ScriptLibrary.NeedsReload(sourced, saved.AddTicks(-4000)));
        Assert.False(ScriptLibrary.NeedsReload(sourced, null));
        Assert.False(ScriptLibrary.NeedsReload(Script(sourceModified: saved), saved.AddSeconds(100)));
        var unknownBaseline = Script(sourcePath: "/tmp/talk.md");
        Assert.True(ScriptLibrary.NeedsReload(unknownBaseline, saved));
        Assert.False(ScriptLibrary.NeedsReload(unknownBaseline, null));
    }

    [Fact]
    public void PositionCarriedByMatchingText()
    {
        var old = Words("alpha bravo charlie delta echo foxtrot golf hotel india juliet kilo lima mike november oscar papa");
        var inserted = Words("an entirely new paragraph has landed above where we were reading from before");
        var @new = old.Take(4).Concat(inserted).Concat(old.Skip(4)).ToArray();
        var carried = PositionCarry.AfterReloading(old, @new, 6);
        Assert.Equal(6 + inserted.Length, carried);
        Assert.Equal("golf", @new[(int)carried]);
        Assert.Equal(6 + inserted.Length + 0.4, PositionCarry.AfterReloading(old, @new, 6.4), 9);
        Assert.Equal(5, PositionCarry.AfterReloading(old, old.Skip(3).ToArray(), 8));
        Assert.Equal(6, PositionCarry.AfterReloading(old, Words("ALPHA, bravo! Charlie; delta... echo foxtrot (golf) hotel india juliet kilo lima mike november oscar papa"), 6));
    }

    [Fact]
    public void PositionCarryPicksTheNearestOfRepeatedRuns()
    {
        var phrase = Words("this phrase is repeated verbatim");
        var filler = Enumerable.Range(0, 40).Select(i => $"w{i}").ToArray();
        var old = phrase.Concat(filler).Concat(phrase).Concat(filler).ToArray();
        var at = phrase.Length + filler.Length + 1;
        Assert.Equal(at + 1, PositionCarry.AfterReloading(old, new[] { "intro" }.Concat(old).ToArray(), at));
    }

    [Fact]
    public void PositionCarryFallsBackToFractionAndHandlesShortScripts()
    {
        var old = Enumerable.Range(0, 100).Select(i => $"old{i}").ToArray();
        var @new = Enumerable.Range(0, 200).Select(i => $"fresh{i}").ToArray();
        Assert.Equal(50, PositionCarry.AfterReloading(old, @new, 25));
        Assert.Equal(0, PositionCarry.AfterReloading(old, @new, 0));
        Assert.Equal(200, PositionCarry.AfterReloading(old, @new, 100));
        Assert.Equal(200, PositionCarry.AfterReloading(old, @new, 250));
        Assert.Equal(0, PositionCarry.AfterReloading(old, @new, -3));
        Assert.Equal(0, PositionCarry.AfterReloading(old, @new, double.NaN));
        Assert.Equal(0, PositionCarry.AfterReloading(Array.Empty<string>(), Words("a b c"), 5));
        Assert.Equal(0, PositionCarry.AfterReloading(Words("a b c"), Array.Empty<string>(), 2));
        Assert.Equal(4, PositionCarry.AfterReloading(Words("a b c d"), Words("a b c d e f g h"), 2));
        var same = Words("one two three four five six seven eight nine ten");
        Assert.Equal(9.5, PositionCarry.AfterReloading(same, same, 9.5));
    }

    [Fact]
    public void PositionCarryIsFastOnLongScripts()
    {
        var old = Enumerable.Range(0, 10_000).Select(i => i % 7 == 0 ? $"unique{i}" : "the").ToArray();
        var @new = new[] { "added" }.Concat(old).ToArray();
        var watch = Stopwatch.StartNew();
        double carried = 0;
        for (var i = 0; i < 20; i++) carried = PositionCarry.AfterReloading(old, @new, 7_000);
        Assert.Equal(7_001, carried);
        Assert.True(watch.Elapsed.TotalSeconds < 2);
        var strangers = Enumerable.Range(0, 10_000).Select(i => $"stranger{i}").ToArray();
        watch.Restart();
        Assert.Equal(5_000, PositionCarry.AfterReloading(old, strangers, 5_000));
        Assert.True(watch.Elapsed.TotalSeconds < 1);
    }
}
