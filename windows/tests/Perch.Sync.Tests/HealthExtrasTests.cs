using Perch.Sync.Core;
using Xunit;

namespace Perch.Sync.Tests;

public class HealthExtrasTests
{
    [Fact]
    public void OneStorePerFolderAndARecordedReadingIsAnnounced()
    {
        var dir = T.TempDir();
        Assert.Same(BatteryStores.For(dir), BatteryStores.For(dir));
        var heard = new List<string>();
        void On(string kind) => heard.Add(kind);
        BatteryStores.Recorded += On;
        try
        {
            var when = DateTimeOffset.FromUnixTimeSeconds(1_800_000_000);
            Assert.True(BatteryStores.Record(dir, "mxMaster3S", 80, false, when));
            Assert.False(BatteryStores.Record(dir, "mxMaster3S", 80, false, when.AddMinutes(1)));       // nothing new
            Assert.True(BatteryStores.Record(dir, "mxMaster3S", 79, false, when.AddMinutes(2)));
            Assert.True(BatteryStores.Record(dir, "mxMaster3S", 79, true, when.AddMinutes(3)));         // charging started
            Assert.Equal(new[] { 80, 79, 79 }, BatteryStores.For(dir).Samples("mxMaster3S").Select(s => s.Percent));
            Assert.Contains("mxMaster3S", heard);
        }
        finally { BatteryStores.Recorded -= On; }
    }

    [Fact]
    public void ANonsenseReadingIsNeverRecorded()
    {
        var dir = T.TempDir();
        Assert.False(BatteryStores.Record(dir, "mxMaster3S", -1, false));
        Assert.False(BatteryStores.Record(dir, "mxMaster3S", 101, false));
        Assert.False(BatteryStores.Record(dir, "", 50, false));
        Assert.False(File.Exists(Path.Combine(dir, "battery-mxMaster3S.jsonl")));
    }

    private static string KeysText(int layers, int rows, int cols, ushort[] codes, string options = "0,1")
    {
        var bytes = codes.SelectMany(c => new[] { (byte)(c >> 8), (byte)(c & 0xFF) }).ToArray();
        return $"{layers} {rows} {cols} {options} 638000000000000000\n{Convert.ToBase64String(bytes)}\n";
    }

    [Fact]
    public void TheLastKnownKeysAreReadBigEndianAndRowByRow()
    {
        var parsed = LastKeysFile.Parse(KeysText(2, 1, 3, new ushort[] { 0x0004, 0x0005, 0x0006, 0x7C00, 0x0001, 0x2104 }));
        Assert.NotNull(parsed);
        Assert.Equal(2, parsed!.Layers);
        Assert.Equal(new[] { 0, 1 }, parsed.Options);
        Assert.Equal(new[] { 4, 5, 6 }, parsed.Layer(0));
        Assert.Equal(new[] { 0x7C00, 1, 0x2104 }, parsed.Layer(1));
        Assert.Empty(parsed.Layer(2));
        Assert.Equal(DateTimeKind.Utc, parsed.SavedUtc.Kind);
    }

    [Fact]
    public void ADamagedLastKeysFileIsIgnored()
    {
        Assert.Null(LastKeysFile.Parse(""));
        Assert.Null(LastKeysFile.Parse("1 1 1 0 5\n"));
        Assert.Null(LastKeysFile.Parse("1 1 1 0 638000000000000000\n!!!notbase64\n"));
        Assert.Null(LastKeysFile.Parse("2 2 2 0 638000000000000000\nAAAA\n"));          // fewer bytes than the header promises
        Assert.Null(LastKeysFile.Parse("0 1 1 0 638000000000000000\nAAAA\n"));
        Assert.Null(LastKeysFile.Load(T.TempDir(), 0x4f57, 0x4110));                    // no file at all
    }

    [Fact]
    public void TheFileIsFoundWhereTheKeyboardsFeatureKeepsIt()
    {
        var dir = T.TempDir();
        var path = LastKeysFile.PathFor(dir, 0x4f57, 0x4110);
        Assert.EndsWith(Path.Combine("keyboard-state", "4f57-4110.last-keys"), path);
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        File.WriteAllText(path, KeysText(1, 1, 2, new ushort[] { 4, 5 }));
        Assert.Equal(new[] { 4, 5 }, LastKeysFile.Load(dir, 0x4f57, 0x4110)!.Layer(0));
    }

    [Fact]
    public void NeverPressedKeysNeedEnoughCountingToMeanAnything()
    {
        Assert.False(KeyHeatReport.ShowNeverPressed(2, 5000));
        Assert.False(KeyHeatReport.ShowNeverPressed(10, 299));
        Assert.True(KeyHeatReport.ShowNeverPressed(3, 300));
    }

    [Fact]
    public void HeatGetsStrongerAsAKeyGetsBusier()
    {
        Assert.Equal((byte)0, KeyHeatReport.Colour(0).A);
        Assert.Equal((byte)0, KeyHeatReport.Colour(double.NaN).A);
        var low = KeyHeatReport.Colour(0.1); var high = KeyHeatReport.Colour(1);
        Assert.True(high.A > low.A);
        Assert.True(high.G < low.G);                    // deeper orange
        Assert.Equal((byte)255, high.A);
        Assert.Equal(KeyHeatReport.Colour(1), KeyHeatReport.Colour(5));         // clamped
    }

    [Fact]
    public void ResettingKeepsASafetyCopyThatUndoPutsBackExactly()
    {
        // What Perch Settings' "Reset everything to defaults" does around the swap: save the copy first, then the defaults, and Undo loads the copy.
        var folder = T.TempDir();
        var config = Perch.Core.Config.AppConfig.Starter();
        config.Profiles[0].Bindings.Add(new Perch.Core.Config.ButtonBinding(Perch.Core.Config.Trigger.Button(3), new Perch.Core.Config.ActionSpec(Perch.Core.Config.ActionKinds.System) { SystemAction = "snapLeft" }, "my own"));
        var before = Perch.Core.Config.ConfigStore.Encode(config);
        var path = new SafetyCopies(folder).Save(config, "reset");
        Assert.NotNull(path);
        Assert.Contains("config-before-reset-", Path.GetFileName(path));
        Assert.NotEqual(before, Perch.Core.Config.ConfigStore.Encode(Perch.Core.Config.AppConfig.Starter()));
        Assert.Equal(before, Perch.Core.Config.ConfigStore.Encode(SafetyCopies.Load(path!)!));
        Assert.Null(SafetyCopies.Load(Path.Combine(folder, "missing.json")));
    }

    [Fact]
    public void AnUnchangedReadingCostsNoFileRead()
    {
        var dir = T.TempDir();
        var when = DateTimeOffset.FromUnixTimeSeconds(1_800_000_000);
        Assert.True(BatteryStores.Record(dir, "kind", 50, false, when));
        File.Delete(Path.Combine(dir, "battery-kind.jsonl"));                       // the answer must come from memory
        Assert.False(BatteryStores.Record(dir, "kind", 50, false, when.AddMinutes(2)));
        Assert.True(BatteryStores.Record(dir, "kind", 50, false, when.AddMinutes(31)));
    }
}
