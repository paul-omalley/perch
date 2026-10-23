using System.Text.Json;
using Perch.Core.Config;
using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

/// <summary>The Zoom and Draw settings (global/zoomTools): the Mac's JSON, read forgivingly, written back whole, and held to their limits.</summary>
public class ZoomToolsSettingsTests
{
    private const string MacJson = """{"zoomKeyCode":6,"zoomModifiers":["control","option"],"drawKeyCode":2,"drawModifiers":["control"],"breakKeyCode":11,"breakModifiers":["command","shift"],"zoomStartLevel":3,"zoomAnimates":false,"penColor":{"r":0,"g":0.5,"b":1,"a":1},"penWidth":8,"highlighterOpacity":0.5,"textSize":48,"breakMinutes":15,"breakBackground":{"r":0.1,"g":0.1,"b":0.2,"a":1},"breakShowElapsed":false,"breakSound":false,"breakSoundName":"Submarine","somethingNew":{"x":1}}""";

    private static ZoomToolsSettings Read(string json) => JsonSerializer.Deserialize<ZoomToolsSettings>(json, ConfigJson.Options)!;
    private static string Write(ZoomToolsSettings s) => JsonSerializer.Serialize(s, ConfigJson.Options);

    [Fact]
    public void DefaultsAreOffWithNoHotKeys()
    {
        var s = new ZoomToolsSettings();
        Assert.Null(s.ZoomKeyCode); Assert.Null(s.DrawKeyCode); Assert.Null(s.BreakKeyCode);
        Assert.Null(s.ZoomHotKey); Assert.Null(s.DrawHotKey); Assert.Null(s.BreakHotKey);
        Assert.Equal(2, s.ZoomStartLevel);
        Assert.True(s.ZoomAnimates);
        Assert.Equal((1.0, 0.12, 0.10), (s.PenColor.R, s.PenColor.G, s.PenColor.B));
        Assert.Equal(4, s.PenWidth);
        Assert.Equal(0.35, s.HighlighterOpacity);
        Assert.Equal(36, s.TextSize);
        Assert.Equal(10, s.BreakMinutes);
        Assert.Equal((0.0, 0.0, 0.0), (s.BreakBackground.R, s.BreakBackground.G, s.BreakBackground.B));
        Assert.True(s.BreakShowElapsed);
        Assert.True(s.BreakSound);
    }

    [Fact]
    public void TheMacsJsonIsReadKeyByKey()
    {
        var s = Read(MacJson);
        Assert.Equal(6, s.ZoomKeyCode);
        Assert.Equal(new[] { "control", "option" }, s.ZoomModifiers);
        Assert.Equal(2, s.DrawKeyCode);
        Assert.Equal(11, s.BreakKeyCode);
        Assert.Equal(new[] { "command", "shift" }, s.BreakModifiers);
        Assert.Equal(3, s.ZoomStartLevel);
        Assert.False(s.ZoomAnimates);
        Assert.Equal(1, s.PenColor.B);
        Assert.Equal(8, s.PenWidth);
        Assert.Equal(0.5, s.HighlighterOpacity);
        Assert.Equal(48, s.TextSize);
        Assert.Equal(15, s.BreakMinutes);
        Assert.Equal(0.2, s.BreakBackground.B);
        Assert.False(s.BreakShowElapsed);
        Assert.False(s.BreakSound);
        Assert.Equal("Submarine", s.BreakSoundName);
    }

    [Fact]
    public void ItRoundTripsAndKeepsKeysThisVersionDoesNotKnow()
    {
        var s = Read(MacJson);
        var json = Write(s);
        Assert.Equal(s, Read(json));
        using var doc = JsonDocument.Parse(json);
        Assert.Equal(1, doc.RootElement.GetProperty("somethingNew").GetProperty("x").GetInt32());
        Assert.Equal(6, doc.RootElement.GetProperty("zoomKeyCode").GetInt32());
        Assert.Equal(15, doc.RootElement.GetProperty("breakMinutes").GetInt32());
    }

    [Fact]
    public void NoShortcutIsLeftOutOfTheJsonLikeTheMac()
    {
        using var doc = JsonDocument.Parse(Write(new ZoomToolsSettings()));
        Assert.False(doc.RootElement.TryGetProperty("zoomKeyCode", out _));
        Assert.False(doc.RootElement.TryGetProperty("breakKeyCode", out _));
        Assert.Equal(0, doc.RootElement.GetProperty("zoomModifiers").GetArrayLength());
        Assert.Equal(10, doc.RootElement.GetProperty("breakMinutes").GetInt32());
    }

    [Fact]
    public void AKeyOfTheWrongTypeTakesItsDefaultAndTheRestSurvive()
    {
        var s = Read("""{"penWidth":"wide","zoomModifiers":[1,2],"breakMinutes":[],"zoomAnimates":"yes","penColor":3,"zoomKeyCode":1.5,"breakSoundName":7,"textSize":60}""");
        Assert.Equal(4, s.PenWidth);
        Assert.Empty(s.ZoomModifiers);
        Assert.Equal(10, s.BreakMinutes);
        Assert.True(s.ZoomAnimates);
        Assert.Equal(1, s.PenColor.R);
        Assert.Equal(0.12, s.PenColor.G);
        Assert.Null(s.ZoomKeyCode);                      // not a whole number
        Assert.Equal(ZoomToolsSettings.DefaultSoundName, s.BreakSoundName);
        Assert.Equal(60, s.TextSize);
    }

    [Theory]
    [InlineData("""[1,2]""")]
    [InlineData("""42""")]
    [InlineData("""{}""")]
    public void NotAnObjectOrAnEmptyOneIsTheDefaults(string json) => Assert.Equal(new ZoomToolsSettings(), Read(json));

    [Fact]
    public void ClampedHoldsEveryValueToItsLimits()
    {
        var high = new ZoomToolsSettings { ZoomStartLevel = 99, PenWidth = 500, HighlighterOpacity = 3, TextSize = 9000, BreakMinutes = 9999 }.Clamped();
        Assert.Equal((8.0, 40.0, 0.8, 200.0, 180), (high.ZoomStartLevel, high.PenWidth, high.HighlighterOpacity, high.TextSize, high.BreakMinutes));
        var low = new ZoomToolsSettings { ZoomStartLevel = 0, PenWidth = -3, HighlighterOpacity = 0, TextSize = 1, BreakMinutes = -5 }.Clamped();
        Assert.Equal((1.25, 1.0, 0.1, 12.0, 1), (low.ZoomStartLevel, low.PenWidth, low.HighlighterOpacity, low.TextSize, low.BreakMinutes));
        var odd = new ZoomToolsSettings { PenColor = new RGBA(2, -1, 0.5, 9) }.Clamped();
        Assert.Equal((1.0, 0.0, 0.5, 1.0), (odd.PenColor.R, odd.PenColor.G, odd.PenColor.B, odd.PenColor.A));
        Assert.Equal(64, new ZoomToolsSettings { BreakSoundName = new string('x', 100) }.Clamped().BreakSoundName.Length);
        Assert.Equal("Glass", new ZoomToolsSettings { BreakSoundName = "  Glass " }.Clamped().BreakSoundName);
    }

    [Fact]
    public void ClampedLeavesTheOriginalAlone()
    {
        var s = new ZoomToolsSettings { PenWidth = 500 };
        _ = s.Clamped();
        Assert.Equal(500, s.PenWidth);
    }

    [Fact]
    public void ShortcutsBecomeWindowsHotKeys()
    {
        var s = Read(MacJson);
        Assert.Equal(0x5A, s.ZoomHotKey!.Value.Vk);                                 // Mac key 6 is Z
        Assert.Equal(MacKeyMap.ModControl | MacKeyMap.ModAlt | MacKeyMap.ModNoRepeat, s.ZoomHotKey.Value.Modifiers);
        Assert.Equal(0x44, s.DrawHotKey!.Value.Vk);                                 // Mac key 2 is D
        Assert.Equal(0x42, s.BreakHotKey!.Value.Vk);                                // Mac key 11 is B
        Assert.Equal(MacKeyMap.ModWin | MacKeyMap.ModShift | MacKeyMap.ModNoRepeat, s.BreakHotKey.Value.Modifiers);
    }

    [Fact]
    public void SoundNamesMapToWindowsAliases()
    {
        Assert.Equal("SystemHand", ZoomToolsSettings.WindowsSoundAlias("systemhand"));
        Assert.Equal("SystemNotification", ZoomToolsSettings.WindowsSoundAlias("Submarine"));
        Assert.Equal("SystemAsterisk", ZoomToolsSettings.WindowsSoundAlias("Glass"));
        Assert.Equal("SystemAsterisk", ZoomToolsSettings.WindowsSoundAlias("not a sound"));
        Assert.Equal("SystemAsterisk", ZoomToolsSettings.WindowsSoundAlias(null));
        Assert.Equal("SystemAsterisk", ZoomToolsSettings.WindowsSoundAlias(ZoomToolsSettings.DefaultSoundName));
        Assert.All(ZoomToolsSettings.BreakSounds, s => Assert.Equal(s.Alias, ZoomToolsSettings.WindowsSoundAlias(s.Alias)));
    }

    [Fact]
    public void ItLivesInTheConfigUnderTheMacsName()
    {
        var config = new AppConfig();
        Assert.Equal("zoomTools", PointerConfig.ZoomToolsSection);
        Assert.Equal(new ZoomToolsSettings(), PointerConfig.ZoomTools(config));
        PointerConfig.UpdateZoomTools(config, z => { z.DrawKeyCode = 2; z.DrawModifiers.Add("control"); z.BreakMinutes = 5; });
        var again = ConfigStore.Decode(ConfigStore.Encode(config));
        Assert.Equal(2, PointerConfig.ZoomTools(again).DrawKeyCode);
        Assert.Equal(5, PointerConfig.ZoomTools(again).BreakMinutes);
        Assert.Equal(PointerConfig.ZoomTools(config), PointerConfig.ZoomTools(again));
    }
}
