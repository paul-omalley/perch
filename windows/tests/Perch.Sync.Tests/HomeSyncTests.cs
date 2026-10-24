using System.Text.Json;
using Perch.Core.Config;
using Perch.Pointer.Core;
using Perch.Sync.Core;
using Xunit;

namespace Perch.Sync.Tests;

/// <summary>Home's quick actions travel with sync and backup under the Mac's item name, global/home, in the Mac's shape: { "quickActions": [ids] }.</summary>
public class HomeSyncTests
{
    [Fact]
    public void ItIsASharedItemThisPcReadsItself()
    {
        Assert.True(ConfigItems.IsNative("global/home"));
        Assert.Contains(ConfigItems.Globals, g => g.ConfigSection == PointerConfig.HomeSection && g.Name == "home" && g.Kind == JsonValueKind.Object);
        Assert.Equal("Home (quick actions)", ConfigItems.Title("global/home", k => k));       // the Mac's words
        Assert.Contains("global/home", ConfigItems.NativeGlobalKeys());
        Assert.DoesNotContain("global/home", ConfigItems.OriginalNative);
    }

    [Fact]
    public void TheQuickActionsRoundTripThroughAnItem()
    {
        var config = new AppConfig();
        PointerConfig.UpdateHome(config, h => h.QuickActions = new List<string> { "zoom", "workspace:w1", "pause" });
        var items = ConfigItems.Items(config);
        Assert.True(items.ContainsKey("global/home"));
        var other = new AppConfig();
        ConfigItems.Apply(items, other);
        Assert.Equal(PointerConfig.Home(config), PointerConfig.Home(other));
        Assert.Equal(new[] { "zoom", "workspace:w1", "pause" }, PointerConfig.Home(other).QuickActions);
    }

    [Fact]
    public void WhatTheMacWroteSurvivesAnItemRoundTripIncludingKeysWeDoNotKnow()
    {
        const string mac = """{"quickActions":["keep-awake","spotlight","future-thing","workspace:gone"],"newerMacKey":{"a":[1,2]}}""";
        var config = new AppConfig();
        ConfigItems.Apply(new Dictionary<string, JsonElement> { ["global/home"] = JsonDocument.Parse(mac).RootElement.Clone() }, config);
        Assert.Equal(new[] { "keep-awake", "spotlight", "future-thing", "workspace:gone" }, PointerConfig.Home(config).QuickActions);

        var edited = PointerConfig.Copy(config);
        PointerConfig.UpdateHome(edited, h => h.Set("zoom", true));
        var sent = ConfigItems.Items(edited)["global/home"];
        Assert.Equal(new[] { "keep-awake", "spotlight", "future-thing", "workspace:gone", "zoom" },
                     sent.GetProperty("quickActions").EnumerateArray().Select(e => e.GetString()).ToArray());
        Assert.Equal(2, sent.GetProperty("newerMacKey").GetProperty("a")[1].GetInt32());      // an id or a key this version does not know is carried through
    }

    [Fact]
    public void ItSitsInTheFileAsTheMacKeepsIt()
    {
        // In config.json the item is the top-level "home" object, beside the other sections.
        var text = ConfigStore.Encode(Edited());
        using var doc = JsonDocument.Parse(text);
        Assert.Equal("draw", doc.RootElement.GetProperty("home").GetProperty("quickActions")[0].GetString());
        var viaFile = ConfigItems.Items(ConfigStore.Decode(text))["global/home"];
        Assert.Equal(new[] { "draw" }, viaFile.GetProperty("quickActions").EnumerateArray().Select(e => e.GetString()).ToArray());
        Assert.Single(viaFile.EnumerateObject());
    }

    private static AppConfig Edited()
    {
        var c = new AppConfig();
        PointerConfig.UpdateHome(c, h => h.QuickActions = new List<string> { "draw" });
        return c;
    }

    [Fact]
    public void AnEmptyConfigSendsNothingAndAnArrayIsNotStored()
    {
        // A PC that never changed Home sends no item, so it never overwrites what the Mac chose.
        Assert.False(ConfigItems.Items(new AppConfig()).ContainsKey("global/home"));
        var config = new AppConfig();
        ConfigItems.Apply(new Dictionary<string, JsonElement> { ["global/home"] = JsonDocument.Parse("[]").RootElement.Clone() }, config);
        Assert.False(config.Extra?.ContainsKey("home") ?? false);
        Assert.Equal(new HomeSettings(), PointerConfig.Home(config));
    }
}
