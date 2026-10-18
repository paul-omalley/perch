using Perch.Devices.Core;
using Xunit;

namespace Perch.Devices.Tests;

public class ElecomCatalogTests
{
    private static ElecomCatalog Real() => ElecomCatalog.Parse(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "catalog.json")));

    [Fact]
    public void TheShippedCatalogueParses()
    {
        var c = Real();
        Assert.Equal(91, c.Entries.Count);
        Assert.All(c.Entries, e => Assert.Equal(0x056E, e.Vid));
        Assert.All(c.Entries, e => Assert.False(string.IsNullOrEmpty(e.Name)));
    }

    [Fact]
    public void ModelsAreFoundByProductId()
    {
        var c = Real();
        var ist = c.ForPid(0x018A)!;
        Assert.Equal("M-IPT10MR", ist.Name);
        Assert.Equal(8, ist.Buttons);
        Assert.True(ist.Wheel);
        Assert.True(ist.Tilt);
        Assert.Equal("elecom-M-IPT10MR_setting.png", ist.ImageFile);
        var huge = c.ForPid(0x010C)!;
        Assert.Equal("M-HT1UR", huge.Name);
        Assert.Equal("Wired", huge.ConnectLabel);
        Assert.Equal("Wireless dongle", c.ForPid(0x010D)!.ConnectLabel);
        Assert.Null(c.ForPid(0x01A9));      // the Bridge G1000 dongle is not a mouse model
        Assert.Null(c.ForPid(0x7777));
    }

    [Fact]
    public void ARepeatedProductIdTakesTheFirstRow()
    {
        var c = Real();
        Assert.Equal(2, c.Entries.Count(e => e.Pid == 0x11B));
        Assert.Equal("M-XGx10DB", c.ForPid(0x11B)!.Name);
    }

    [Fact]
    public void EveryPictureNamedIsAFileWeShip()
    {
        // The images live next to catalog.json in the Devices project's Assets folder.
        var dir = Path.GetFullPath(Path.Combine(AppContext.BaseDirectory, "..", "..", "..", "..", "..", "src", "Perch.Devices", "Assets", "ElecomCatalog"));
        if (!Directory.Exists(dir)) return;       // run from somewhere else: nothing to check
        foreach (var e in Real().Entries.Where(e => e.Image != null))
            Assert.True(File.Exists(Path.Combine(dir, e.ImageFile!)), e.ImageFile);
    }

    [Fact]
    public void ThePickerOffersEachModelNameOnceInOrder()
    {
        var models = Real().Models();
        Assert.Equal(models.Count, models.Select(m => m.Name.ToLowerInvariant()).Distinct().Count());
        Assert.Equal(models.Select(m => m.Name).OrderBy(n => n, StringComparer.OrdinalIgnoreCase).ToArray(), models.Select(m => m.Name).ToArray());
        Assert.True(models.Count < 91);
    }

    [Fact]
    public void PinsAndCropComeThrough()
    {
        var e = Real().ForPid(0x13A)!;
        Assert.Equal(7, e.Pins.Count);
        Assert.Equal("Button1", e.Pins[0].Name);
        Assert.Equal(-8.6, e.Pins[0].X);
        Assert.Equal(4, e.Crop!.Length);
    }

    [Fact]
    public void ABadOrEmptyCatalogueGivesAnEmptyOne()
    {
        Assert.Empty(ElecomCatalog.Parse(null).Entries);
        Assert.Empty(ElecomCatalog.Parse("").Entries);
        Assert.Empty(ElecomCatalog.Parse("{ not json").Entries);
        Assert.Empty(ElecomCatalog.Parse("{\"a\":1}").Entries);
    }

    [Fact]
    public void CropFractionsBecomePixelsInsideTheImage()
    {
        Assert.Equal((0, 0, 400, 300), ElecomCatalog.CropPixels(null, 400, 300));
        Assert.Equal((100, 0, 200, 270), ElecomCatalog.CropPixels(new[] { 0.25, 0, 0.5, 0.9 }, 400, 300));
        // Never outside the picture and never empty, even for nonsense.
        var (x, y, w, h) = ElecomCatalog.CropPixels(new[] { 0.9, 0.9, 0.9, 0.9 }, 100, 100);
        Assert.True(x + w <= 100 && y + h <= 100 && w >= 1 && h >= 1);
        var z = ElecomCatalog.CropPixels(new[] { -1.0, -1.0, 0.0, 0.0 }, 100, 100);
        Assert.True(z.Width >= 1 && z.Height >= 1);
        Assert.Equal((0, 0, 0, 0), ElecomCatalog.CropPixels(null, 0, 0));
    }
}
