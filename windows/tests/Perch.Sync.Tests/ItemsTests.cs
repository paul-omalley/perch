using System.Text.Json;
using Perch.Core.Config;
using Perch.Sync.Core;
using Xunit;

namespace Perch.Sync.Tests;

public class ItemsTests
{
    [Fact]
    public void ThePresentingToolsAreSharedItemsThisPcReadsItself()
    {
        foreach (var key in new[] { "global/keepAwake", "global/desktop", "global/mirror" }) Assert.True(ConfigItems.IsNative(key), key);
    }

    // A config as the Mac writes it, with sections this PC does not model, and one it would never know.
    private const string MacConfig = """
    {
      "version": 2,
      "bindings": [ { "trigger": {"kind":"hidBit","value":3}, "action": {"kind":"shortcut","keyCode":38,"modifiers":["command"],"futureField":1}, "note": "back" } ],
      "profiles": [ { "device": "istPro", "app": "com.apple.Safari", "appName": "Safari", "bindings": [ { "trigger": {"kind":"hidBit","value":4}, "action": {"kind":"none"} } ], "extraProfileField": true } ],
      "gate": { "holdSeconds": 0.35, "unknownGateField": [1,2] },
      "effects": { "magnifier": { "zoom": 2 } },
      "pointerSpeed": { "factor": 0.4 },
      "scroll": { "mode": "free" },
      "deviceSettings": { "istPro": { "dpi": 1200 }, "huge": {}, "mxMaster3S": { "smartShift": true } },
      "deviceOverrides": { "istPro": { "scroll": { "mode": "x" } } },
      "somethingNew": { "keep": "me" }
    }
    """;

    private static AppConfig Config() => ConfigStore.Decode(MacConfig);

    [Fact]
    public void SettingsBecomeItemsWithTheMacsNames()
    {
        var items = ConfigItems.Items(Config());
        Assert.Equal(new[]
        {
            "device/istPro/overrides", "device/istPro/settings", "device/mxMaster3S/settings", "global/bindings", "global/effects", "global/gate",
            "global/pointerSpeed", "global/scroll", "profile/istPro/com.apple.Safari",
        }, items.Keys.OrderBy(k => k, StringComparer.Ordinal));
        Assert.DoesNotContain("device/huge/settings", items.Keys);                                  // "nothing chosen": the Mac does not send those
        Assert.Equal(1200, items["device/istPro/settings"].GetProperty("dpi").GetInt32());
        Assert.Equal("Safari", items["profile/istPro/com.apple.Safari"].GetProperty("appName").GetString());
        Assert.DoesNotContain("somethingNew", string.Join(",", items.Keys));                        // not a synced section
        Assert.Equal(JsonValueKind.Array, items["global/bindings"].ValueKind);
    }

    [Fact]
    public void ApplyingTheSameItemsChangesNothingAndLosesNothing()
    {
        var config = Config();
        var before = ConfigStore.Encode(config);
        ConfigItems.Apply(ConfigItems.Items(config), config);
        // Unknown members inside bindings, profiles and gate survive, and so does a whole section the app does not know.
        var after = ConfigStore.Encode(config);
        Assert.Contains("futureField", after);
        Assert.Contains("extraProfileField", after);
        Assert.Contains("unknownGateField", after);
        Assert.Contains("somethingNew", after);
        Assert.True(PerchJson.SameItems(ConfigItems.Items(ConfigStore.Decode(before)), ConfigItems.Items(ConfigStore.Decode(after))));
    }

    [Fact]
    public void ItemsFromElsewhereReplaceTheSyncedPartsAndTheRestIsLeftAlone()
    {
        var config = Config();
        var items = ConfigItems.Items(config);
        items["device/istPro/settings"] = T.J("{\"dpi\":800}");
        items.Remove("device/mxMaster3S/settings");                                                 // removed by the other side
        items.Remove("profile/istPro/com.apple.Safari");
        items["profile/any/chrome.exe"] = T.J("{\"app\":\"chrome.exe\",\"appName\":\"Chrome\",\"bindings\":[]}");
        items["global/scroll"] = T.J("{\"mode\":\"smooth\"}");
        items.Remove("global/pointerSpeed");                                                        // a missing global item is left as it is
        ConfigItems.Apply(items, config);
        Assert.Equal(800, config.Extra!["deviceSettings"].GetProperty("istPro").GetProperty("dpi").GetInt32());
        Assert.False(config.Extra["deviceSettings"].TryGetProperty("mxMaster3S", out _));
        Assert.Equal("chrome.exe", Assert.Single(config.Profiles).App);
        Assert.Equal("smooth", config.Extra["scroll"].GetProperty("mode").GetString());
        Assert.Equal(0.4, config.Extra["pointerSpeed"].GetProperty("factor").GetDouble());
        Assert.Equal("me", config.Extra["somethingNew"].GetProperty("keep").GetString());
    }

    [Fact]
    public void TheBindingsRoundTripWithTheirUnknownMembers()
    {
        var config = Config();
        var items = ConfigItems.Items(config);
        var fresh = new AppConfig();
        ConfigItems.Apply(items, fresh);
        var only = Assert.Single(fresh.Bindings);
        Assert.Equal("shortcut", only.Action.Kind);
        Assert.Equal(38, only.Action.KeyCode);
        Assert.True(only.Action.Extra!.ContainsKey("futureField"));
    }

    [Fact]
    public void AFreshWindowsConfigStillMakesTheBindingsItem()
    {
        var items = ConfigItems.Items(new AppConfig());
        Assert.Equal(JsonValueKind.Array, items["global/bindings"].ValueKind);
        Assert.Equal(0, items["global/bindings"].GetArrayLength());
        Assert.Single(items);                                                                       // no gate, effects and so on until something sets them
    }

    [Fact]
    public void ItemsThisPcDoesNotModelAreForeignAndSurvive()
    {
        Assert.True(ConfigItems.IsForeign("registry/istPro"));
        Assert.True(ConfigItems.IsForeign("keyboard/kbd-3434-08d0"));
        Assert.True(ConfigItems.IsForeign("global/somethingNew"));
        Assert.True(ConfigItems.IsForeign("whatever"));
        Assert.False(ConfigItems.IsForeign("global/gate"));
        Assert.False(ConfigItems.IsForeign("global/bindings"));
        Assert.False(ConfigItems.IsForeign("device/istPro/settings"));
        Assert.False(ConfigItems.IsForeign("device/istPro/overrides"));
        Assert.False(ConfigItems.IsForeign("profile/any/any"));
        Assert.True(ConfigItems.IsForeign("device/istPro/other"));
    }

    [Fact]
    public void ProfileKeysMatchTheMac()
    {
        Assert.Equal("profile/any/any", ConfigItems.ProfileKey(null, null));
        Assert.Equal("profile/istPro/any", ConfigItems.ProfileKey("istPro", null));
        Assert.Equal("profile/any/chrome.exe", ConfigItems.ProfileKey(null, "chrome.exe"));
    }

    [Fact]
    public void ItemsHaveNamesInWords()
    {
        string Name(string id) => id == "istPro" ? "IST Pro" : id;
        Assert.Equal("IST Pro: settings", ConfigItems.Title("device/istPro/settings", Name));
        Assert.Equal("IST Pro: pointer and scroll", ConfigItems.Title("device/istPro/overrides", Name));
        Assert.Equal("Buttons for IST Pro in com.apple.Safari", ConfigItems.Title("profile/istPro/com.apple.Safari", Name));
        Assert.Equal("Buttons for all mice in every app", ConfigItems.Title("profile/any/any", Name));
        Assert.Equal("Effects (all mice)", ConfigItems.Title("global/effects", Name));
        Assert.Equal("Shared button settings", ConfigItems.Title("global/bindings", Name));
        Assert.Equal("IST Pro (keys, knobs and lighting)", ConfigItems.Title("keyboard/istPro", Name));
        Assert.Equal("something", ConfigItems.Title("something", Name));
    }

    [Fact]
    public void AConflictIsShownBrieflyAndMacroTextNeverAppears()
    {
        Assert.Equal("removed", ConfigItems.Briefly(null));
        var text = ConfigItems.Briefly(T.J("{\"a\":\"" + new string('x', 300) + "\"}"), 50);
        Assert.Equal(53, text.Length);
        Assert.EndsWith("...", text);
    }

    [Fact]
    public void ARestoreIsAppliedToACopyAndTheOriginalIsUntouched()
    {
        var original = Config();
        var before = ConfigStore.Encode(original);
        var copy = ConfigStore.Decode(ConfigStore.Encode(original));
        ConfigItems.Apply(new Dictionary<string, JsonElement> { ["global/bindings"] = T.J("[]") }, copy);
        Assert.Equal(before, ConfigStore.Encode(original));
        Assert.Empty(copy.Bindings);
        Assert.Empty(copy.Profiles);                                                                // device and profile items missing from a backup are removed
    }
}
