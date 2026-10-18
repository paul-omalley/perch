using System.Text.Json;
using Perch.Core.Config;
using Perch.Sync.Core;
using Xunit;

namespace Perch.Sync.Tests;

public class LocalFilesTests
{
    [Fact]
    public void ForeignItemsAreKeptExactlyAndOnlyForeignOnesAreKept()
    {
        var path = Path.Combine(T.TempDir(), "foreign.json");
        var store = new ForeignItemsStore(path);
        Assert.Empty(store.Load());
        var incoming = new Dictionary<string, JsonElement>
        {
            ["keyboard/kbd-3434-08d0"] = T.J("{\"name\":\"Q13\",\"codes\":[4,5],\"menuValues\":{\"id_x\":1}}"),
            ["registry/istPro"] = T.J("{\"name\":\"IST Pro\",\"maker\":\"ELECOM\",\"buttonNames\":[]}"),
            ["global/gate"] = T.J("{}"),                                                                    // not foreign: never stored here
        };
        store.Replace(incoming);
        var back = store.Load();
        Assert.Equal(new[] { "keyboard/kbd-3434-08d0", "registry/istPro" }, back.Keys.OrderBy(k => k, StringComparer.Ordinal));
        Assert.True(PerchJson.DeepEquals(incoming["keyboard/kbd-3434-08d0"], back["keyboard/kbd-3434-08d0"]));

        store.Merge(new Dictionary<string, JsonElement> { ["keyboard/new"] = T.J("{\"a\":1}"), ["device/x/settings"] = T.J("{}") });    // a restore adds, never deletes
        Assert.Equal(3, store.Load().Count);
        store.Replace(new Dictionary<string, JsonElement> { ["keyboard/new"] = T.J("{\"a\":1}") });                                     // a sync says what the copy holds
        Assert.Equal(new[] { "keyboard/new" }, store.Load().Keys);
        store.Replace(new Dictionary<string, JsonElement>());
        Assert.False(File.Exists(path));
    }

    [Fact]
    public void AForeignFileThatIsDamagedIsTreatedAsEmptyNotACrash()
    {
        var path = Path.Combine(T.TempDir(), "foreign.json");
        File.WriteAllText(path, "{{ nope");
        Assert.Empty(new ForeignItemsStore(path).Load());
    }

    [Fact]
    public void SafetyCopiesKeepTheNewestTenAndCanBePutBack()
    {
        var folder = Path.Combine(T.TempDir(), "safety");
        var copies = new SafetyCopies(folder);
        var config = ConfigStore.Decode("{\"bindings\":[],\"gate\":{\"holdSeconds\":0.4},\"custom\":{\"keep\":1}}");
        string? last = null;
        for (var i = 0; i < 13; i++) last = copies.Save(config, "restore", new DateTimeOffset(2026, 10, 1, 9, 0, i, TimeSpan.Zero));
        Assert.Equal(10, Directory.GetFiles(folder).Length);
        Assert.NotNull(last);
        var loaded = SafetyCopies.Load(last!)!;
        Assert.Equal(0.4, loaded.Extra!["gate"].GetProperty("holdSeconds").GetDouble());
        Assert.Equal(1, loaded.Extra["custom"].GetProperty("keep").GetInt32());                             // unknown sections survive
        Assert.Null(SafetyCopies.Load(Path.Combine(folder, "missing.json")));
        // Two copies in one second do not overwrite each other.
        var a = copies.Save(config, "sync", new DateTimeOffset(2027, 1, 1, 0, 0, 0, TimeSpan.Zero));
        var b = copies.Save(config, "sync", new DateTimeOffset(2027, 1, 1, 0, 0, 0, TimeSpan.Zero));
        Assert.NotEqual(a, b);
    }
}

public class ItemShadowTests
{
    [Fact]
    public void AnItemTheConfigRewritesIsReportedAsItArrivedUntilThePersonChangesIt()
    {
        var path = Path.Combine(T.TempDir(), "shadow.json");
        var shadow = new ItemShadow(path);
        var arrived = new Dictionary<string, JsonElement> { ["global/scroll"] = T.J("{\"mode\":\"free\",\"speed\":1.0}"), ["global/gate"] = T.J("{\"a\":1}") };
        // The config handed back the scroll item without the 1.0 formatting, and the gate item exactly.
        var afterApply = new Dictionary<string, JsonElement> { ["global/scroll"] = T.J("{\"mode\":\"free\"}"), ["global/gate"] = T.J("{\"a\":1}") };
        shadow.Record(arrived, afterApply);
        Assert.Equal(1, shadow.Count);                                                                      // only the one that did not come back identically

        var reported = shadow.Resolve(afterApply);
        Assert.True(PerchJson.DeepEquals(arrived["global/scroll"], reported["global/scroll"]));
        Assert.Equal("{\"mode\":\"free\",\"speed\":1.0}", reported["global/scroll"].GetRawText());

        // Survives a restart.
        var again = new ItemShadow(path);
        var restored = again.Resolve(afterApply)["global/scroll"];
        Assert.True(PerchJson.DeepEquals(arrived["global/scroll"], restored));
        Assert.Contains("1.0", restored.GetRawText());                                                      // the original number text is what comes back

        // The person edits it: the shadow lets go.
        var edited = new Dictionary<string, JsonElement> { ["global/scroll"] = T.J("{\"mode\":\"smooth\"}"), ["global/gate"] = T.J("{\"a\":1}") };
        Assert.Equal("{\"mode\":\"smooth\"}", again.Resolve(edited)["global/scroll"].GetRawText());
        Assert.Equal(0, again.Count);
        Assert.False(File.Exists(path));
    }

    [Fact]
    public void ForeignItemsAreNeverShadowed()
    {
        var shadow = new ItemShadow();
        shadow.Record(new Dictionary<string, JsonElement> { ["keyboard/x"] = T.J("{\"a\":1.0}") }, new Dictionary<string, JsonElement>());
        Assert.Equal(0, shadow.Count);
    }
}
