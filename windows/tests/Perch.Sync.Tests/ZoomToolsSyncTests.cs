using System.Text.Json;
using Perch.Core.Config;
using Perch.Pointer.Core;
using Perch.Sync.Core;
using Xunit;

namespace Perch.Sync.Tests;

/// <summary>Zoom and Draw travels with sync and backup under the Mac's item name, global/zoomTools.</summary>
public class ZoomToolsSyncTests
{
    [Fact]
    public void ItIsASharedItemThisPcReadsItself()
    {
        Assert.True(ConfigItems.IsNative("global/zoomTools"));
        Assert.Contains(ConfigItems.Globals, g => g.ConfigSection == PointerConfig.ZoomToolsSection && g.Name == "zoomTools");
        Assert.Equal("Zoom and Draw", ConfigItems.Title("global/zoomTools", k => k));
        Assert.Contains("global/zoomTools", ConfigItems.NativeGlobalKeys());
    }

    [Fact]
    public void TheSettingsRoundTripThroughAnItem()
    {
        var config = new AppConfig();
        PointerConfig.UpdateZoomTools(config, z => { z.ZoomKeyCode = 6; z.ZoomModifiers.Add("control"); z.PenWidth = 9; z.BreakMinutes = 25; z.BreakSoundName = "Funk"; });
        var items = ConfigItems.Items(config);
        Assert.True(items.ContainsKey("global/zoomTools"));
        var other = new AppConfig();
        ConfigItems.Apply(items, other);
        Assert.Equal(PointerConfig.ZoomTools(config), PointerConfig.ZoomTools(other));
    }

    [Fact]
    public void WhatTheMacWroteSurvivesAnItemRoundTripIncludingKeysWeDoNotKnow()
    {
        const string mac = """{"zoomKeyCode":6,"zoomModifiers":["control"],"drawModifiers":[],"breakModifiers":[],"zoomStartLevel":4,"zoomAnimates":true,"penColor":{"r":1,"g":0,"b":0,"a":1},"penWidth":4,"highlighterOpacity":0.35,"textSize":36,"breakMinutes":10,"breakBackground":{"r":0,"g":0,"b":0,"a":1},"breakShowElapsed":true,"breakSound":true,"breakSoundName":"Glass","macOnly":"kept"}""";
        var config = new AppConfig();
        ConfigItems.Apply(new Dictionary<string, JsonElement> { ["global/zoomTools"] = JsonDocument.Parse(mac).RootElement.Clone() }, config);
        Assert.Equal(4, PointerConfig.ZoomTools(config).ZoomStartLevel);

        var edited = PointerConfig.Copy(config);
        PointerConfig.UpdateZoomTools(edited, z => z.BreakMinutes = 20);
        var sent = ConfigItems.Items(edited)["global/zoomTools"];
        Assert.Equal(20, sent.GetProperty("breakMinutes").GetInt32());
        Assert.Equal("kept", sent.GetProperty("macOnly").GetString());
        Assert.Equal(6, sent.GetProperty("zoomKeyCode").GetInt32());
    }

    [Fact]
    public void AnEmptyConfigSendsNothingAndAnArrayIsNotStored()
    {
        Assert.False(ConfigItems.Items(new AppConfig()).ContainsKey("global/zoomTools"));
        var config = new AppConfig();
        ConfigItems.Apply(new Dictionary<string, JsonElement> { ["global/zoomTools"] = JsonDocument.Parse("[]").RootElement.Clone() }, config);
        Assert.False(config.Extra?.ContainsKey("zoomTools") ?? false);
    }
}
