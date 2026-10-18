using System.Text.Json;
using Perch.Core.Config;
using Perch.Devices.Core;
using Xunit;

namespace Perch.Devices.Tests;

public class CpiSettingsTests
{
    private const string MacConfig = """
    {
      "version": 2,
      "bindings": [],
      "profiles": [],
      "effects": {"freeze": true},
      "deviceSettings": {
        "istPro": {"cpiStages": [500, 1100, 1500], "scrollDirection": "natural", "smoothScroll": {"enabled": true, "strength": 0.5}},
        "mxMaster3S": {"smartShift": true, "dpi": 2000}
      }
    }
    """;

    private static AppConfig Load(string json) => ConfigStore.Decode(json);

    [Fact]
    public void StagesAreReadFromTheMacsFile()
    {
        var c = Load(MacConfig);
        Assert.True(CpiSettings.HasStages(c, "istPro"));
        Assert.Equal(new[] { 500, 1100, 1500 }, CpiSettings.GetStages(c, "istPro"));
    }

    [Fact]
    public void NoStagesMeansTheDefaultsAndNothingToWrite()
    {
        var c = Load("""{"version":2,"bindings":[],"profiles":[]}""");
        Assert.False(CpiSettings.HasStages(c, "istPro"));
        Assert.Equal(new[] { 500, 1000, 1500 }, CpiSettings.GetStages(c, "istPro"));
        Assert.False(CpiSettings.HasStages(Load(MacConfig), "huge"));
    }

    [Fact]
    public void SettingStagesKeepsEverythingElseInTheDevicesEntryAndTheOtherDevices()
    {
        var c = ConfigStore.Decode(ConfigStore.Encode(Load(MacConfig)));
        CpiSettings.SetStages(c, "istPro", new[] { 700, 1100, 2000 });
        var round = ConfigStore.Decode(ConfigStore.Encode(c));

        Assert.Equal(new[] { 700, 1100, 2000 }, CpiSettings.GetStages(round, "istPro"));
        using var doc = JsonDocument.Parse(ConfigStore.Encode(round));
        var ist = doc.RootElement.GetProperty("deviceSettings").GetProperty("istPro");
        Assert.Equal("natural", ist.GetProperty("scrollDirection").GetString());
        Assert.True(ist.GetProperty("smoothScroll").GetProperty("enabled").GetBoolean());
        Assert.Equal(0.5, ist.GetProperty("smoothScroll").GetProperty("strength").GetDouble());
        var mx = doc.RootElement.GetProperty("deviceSettings").GetProperty("mxMaster3S");
        Assert.True(mx.GetProperty("smartShift").GetBoolean());
        Assert.Equal(2000, mx.GetProperty("dpi").GetInt32());
        Assert.True(doc.RootElement.GetProperty("effects").GetProperty("freeze").GetBoolean());
    }

    [Fact]
    public void ASectionOrDeviceThatDoesNotExistYetIsCreated()
    {
        var c = Load("""{"version":2,"bindings":[],"profiles":[]}""");
        CpiSettings.SetStages(c, "istPro", ElecomIstPro.DefaultStages);
        Assert.Equal(new[] { 500, 1000, 1500 }, CpiSettings.GetStages(ConfigStore.Decode(ConfigStore.Encode(c)), "istPro"));

        var d = Load("""{"version":2,"bindings":[],"profiles":[],"deviceSettings":{"huge":{"x":1}}}""");
        CpiSettings.SetStages(d, "istPro", new[] { 100, 200, 300 });
        using var doc = JsonDocument.Parse(ConfigStore.Encode(d));
        Assert.Equal(1, doc.RootElement.GetProperty("deviceSettings").GetProperty("huge").GetProperty("x").GetInt32());
    }

    [Fact]
    public void StoredValuesAreClampedAndWrittenAsAPlainIntegerArray()
    {
        var c = Load(MacConfig);
        CpiSettings.SetStages(c, "istPro", new[] { 5, 99999, 1050 });
        using var doc = JsonDocument.Parse(ConfigStore.Encode(c));
        var arr = doc.RootElement.GetProperty("deviceSettings").GetProperty("istPro").GetProperty("cpiStages");
        Assert.Equal(new[] { 100, 12000, 1100 }, arr.EnumerateArray().Select(e => e.GetInt32()).ToArray());
    }

    [Fact]
    public void AMalformedSectionIsReplacedNotCrashedOn()
    {
        var c = Load("""{"version":2,"bindings":[],"profiles":[],"deviceSettings":[1,2]}""");
        Assert.False(CpiSettings.HasStages(c, "istPro"));
        CpiSettings.SetStages(c, "istPro", new[] { 500, 1000, 1500 });
        Assert.True(CpiSettings.HasStages(c, "istPro"));
    }

    [Fact]
    public void WrongTypedStagesAreTreatedAsNoStages()
    {
        var c = Load("""{"version":2,"bindings":[],"profiles":[],"deviceSettings":{"istPro":{"cpiStages":["a","b"]}}}""");
        Assert.False(CpiSettings.HasStages(c, "istPro"));
    }
}
