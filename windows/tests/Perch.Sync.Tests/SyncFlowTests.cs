using System.Text.Json;
using Perch.Core.Config;
using Perch.Sync.Core;
using Xunit;

namespace Perch.Sync.Tests;

/// <summary>
/// Two PCs (and a Mac's config) syncing through a stand-in server, using the same steps the Windows glue takes: items out of the config,
/// the shadow, the foreign store, the engine, and items back into a copy of the config. This is the closest to running it that a Mac can do.
/// </summary>
public class SyncFlowTests
{
    private static readonly Uri Folder = new("https://sync.example.com/perch-sync");

    private sealed class Pc
    {
        public AppConfig Config;
        public readonly ItemShadow Shadow = new();
        public readonly ForeignItemsStore Foreign = new(Path.Combine(T.TempDir(), "foreign.json"));
        public SyncBase? Base;
        public readonly SyncEngine Engine;

        public Pc(FakeDav dav, string id, AppConfig config)
        {
            Config = config;
            Engine = new SyncEngine(new WebDavClient(new WebDavConfig(Folder, "paul", "secret"), dav), id, "PC " + id);
        }

        public Dictionary<string, JsonElement> Local()
        {
            var items = Shadow.Resolve(ConfigItems.Items(Config));
            foreach (var (k, v) in Foreign.Load()) items[k] = v;
            return items;
        }

        public async Task<SyncResult> Sync(FirstSyncChoice? choice = null)
        {
            var local = Local();
            var result = await Engine.SyncAsync(local, Base, choice);
            if (result.Kind is SyncResult.Kinds.NeedsChoice or SyncResult.Kinds.Conflicts) return result;
            if (!PerchJson.SameItems(result.Items, local))
            {
                var copy = ConfigStore.Decode(ConfigStore.Encode(Config));
                ConfigItems.Apply(result.Items, copy);
                Config = copy;
                Foreign.Replace(result.Items);
                Shadow.Record(result.Items, ConfigItems.Items(Config));
            }
            Base = result.Base;
            return result;
        }
    }

    private const string MacConfig = """
    {
      "version": 2,
      "bindings": [ { "trigger": {"kind":"hidBit","value":3}, "action": {"kind":"shortcut","keyCode":38,"modifiers":["command"],"newMacField":1.0}, "note": "back" } ],
      "profiles": [ { "device": "istPro", "app": "com.apple.Safari", "appName": "Safari", "bindings": [ { "trigger": {"kind":"hidBit","value":4}, "action": {"kind":"none"} } ] } ],
      "gate": { "holdSeconds": 0.35 }, "effects": { "zoom": 2.0 }, "pointerSpeed": { "factor": 0.4 }, "scroll": { "mode": "free" },
      "deviceSettings": { "istPro": { "dpi": 1200, "smoothScroll": { "enabled": true, "gain": 1.0 } } },
      "deviceOverrides": {}
    }
    """;

    private static Dictionary<string, JsonElement> MacOnlyItems() => new()
    {
        ["keyboard/kbd-3434-08d0"] = T.J("{\"name\":\"Q13\",\"vendorID\":13364,\"productID\":2256,\"protocolVersion\":12,\"layers\":1,\"rows\":1,\"cols\":2,\"codes\":[4,5],\"layoutOptions\":[],\"menuValues\":{}}"),
        ["registry/istPro"] = T.J("{\"name\":\"IST Pro\",\"maker\":\"ELECOM\",\"buttonNames\":[\"a\"]}"),
    };

    [Fact]
    public async Task AMacsSettingsArriveOnAPcAndThenNothingBouncesBack()
    {
        var dav = new FakeDav();
        // The Mac's items, including ones Windows does not model, go up as the Mac would send them.
        var mac = new SyncEngine(new WebDavClient(new WebDavConfig(Folder, "paul", "secret"), dav), "MAC", "Studio");
        var macItems = ConfigItems.Items(ConfigStore.Decode(MacConfig));
        foreach (var (k, v) in MacOnlyItems()) macItems[k] = v;
        var macBase = (await mac.SyncAsync(macItems, null)).Base;

        var pc = new Pc(dav, "WIN", new AppConfig());
        Assert.Equal(SyncResult.Kinds.NeedsChoice, (await pc.Sync()).Kind);
        var first = await pc.Sync(FirstSyncChoice.UseSyncedCopy);
        Assert.Equal(SyncResult.Kinds.Pulled, first.Kind);
        Assert.Equal(1200, pc.Config.Extra!["deviceSettings"].GetProperty("istPro").GetProperty("dpi").GetInt32());
        Assert.Equal("Safari", Assert.Single(pc.Config.Profiles).AppName);
        Assert.Equal(2, pc.Foreign.Load().Count);                                                     // the keyboard and the device name are kept aside

        // Nothing is sent back by a PC that changed nothing: no write, however the config re-encodes what it was given.
        dav.Log.Clear();
        var again = await pc.Sync();
        Assert.Equal(SyncResult.Kinds.UpToDate, again.Kind);
        Assert.DoesNotContain(dav.Log, l => l.StartsWith("PUT"));

        // The Mac still sees exactly what it wrote, keyboards and names included, so syncing from Windows deleted nothing.
        var back = await mac.SyncAsync(macItems, macBase);
        Assert.Equal(SyncResult.Kinds.UpToDate, back.Kind);
        Assert.Contains("keyboard/kbd-3434-08d0", dav.Current!.Values.Keys);
    }

    [Fact]
    public async Task AChangeOnWindowsReachesTheMacAndTheOtherPcAndNothingElseMoves()
    {
        var dav = new FakeDav();
        var a = new Pc(dav, "A", ConfigStore.Decode(MacConfig));
        await a.Sync();                                                                               // creates the copy
        var b = new Pc(dav, "B", new AppConfig());
        await b.Sync(); await b.Sync(FirstSyncChoice.UseSyncedCopy);                                 // meets it

        // A changes the DPI. The rest of the Mac-written config is left exactly as it was.
        var edited = ConfigStore.Decode(ConfigStore.Encode(a.Config));
        edited.Extra!["deviceSettings"] = T.J("{\"istPro\":{\"dpi\":1600,\"smoothScroll\":{\"enabled\":true,\"gain\":1.0}}}");
        a.Config = edited;
        var push = await a.Sync();
        Assert.Equal(SyncResult.Kinds.Pushed, push.Kind);
        Assert.Equal(new[] { "device/istPro/settings" }, push.Sent);

        var pull = await b.Sync();
        Assert.Equal(SyncResult.Kinds.Pulled, pull.Kind);
        Assert.Equal(1600, b.Config.Extra!["deviceSettings"].GetProperty("istPro").GetProperty("dpi").GetInt32());
        Assert.Equal(SyncResult.Kinds.UpToDate, (await b.Sync()).Kind);
        Assert.Equal(SyncResult.Kinds.UpToDate, (await a.Sync()).Kind);
        // And the original number text the Mac wrote is what both report.
        Assert.Contains("1.0", dav.Current!.Items["device/istPro/settings"].Value.GetRawText());
    }

    [Fact]
    public async Task APcDeletingAProfileDeletesItEverywhere()
    {
        var dav = new FakeDav();
        var a = new Pc(dav, "A", ConfigStore.Decode(MacConfig));
        await a.Sync();
        var b = new Pc(dav, "B", new AppConfig());
        await b.Sync(); await b.Sync(FirstSyncChoice.UseSyncedCopy);
        Assert.Single(b.Config.Profiles);
        b.Config = ConfigStore.Decode(ConfigStore.Encode(b.Config));
        b.Config.Profiles.Clear();
        Assert.Equal(SyncResult.Kinds.Pushed, (await b.Sync()).Kind);
        Assert.Equal(SyncResult.Kinds.Pulled, (await a.Sync()).Kind);
        Assert.Empty(a.Config.Profiles);
        Assert.DoesNotContain("profile/istPro/com.apple.Safari", dav.Current!.Values.Keys);
    }

    [Fact]
    public async Task TheSameItemChangedOnTwoPcsIsAConflictNotAnOverwrite()
    {
        var dav = new FakeDav();
        var a = new Pc(dav, "A", ConfigStore.Decode(MacConfig));
        await a.Sync();
        var b = new Pc(dav, "B", new AppConfig());
        await b.Sync(); await b.Sync(FirstSyncChoice.UseSyncedCopy);
        a.Config = ConfigStore.Decode(ConfigStore.Encode(a.Config)); a.Config.Extra!["scroll"] = T.J("{\"mode\":\"a\"}");
        b.Config = ConfigStore.Decode(ConfigStore.Encode(b.Config)); b.Config.Extra!["scroll"] = T.J("{\"mode\":\"b\"}");
        await a.Sync();
        var clash = await b.Sync();
        Assert.Equal(SyncResult.Kinds.Conflicts, clash.Kind);
        Assert.Equal("global/scroll", Assert.Single(clash.Conflicts).Key);
        Assert.Equal("a", dav.Current!.Values["global/scroll"].GetProperty("mode").GetString());      // nothing was overwritten
    }
}
