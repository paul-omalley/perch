using Perch.Core.Config;
using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

/// <summary>The magnifier's last two options: the lens size presets, and showing the pointer inside the lens.</summary>
public class LensOptionsTests
{
    [Fact]
    public void TheLensSizePresetsAreTheMacsAndFitTheSlider()
    {
        Assert.Equal(new[] { ("Small", 200.0), ("Medium", 310.0), ("Large", 440.0) }, RingSettings.LensSizePresets);
        foreach (var (_, value) in RingSettings.LensSizePresets)
            Assert.Equal(value, new RingSettings { MagnifierLength = value }.Clamped().MagnifierLength);
        Assert.Equal(310, new RingSettings().MagnifierLength);       // the default is the Medium preset
    }

    [Fact]
    public void ShowingThePointerInTheLensIsKeptInTheFileForEveryMouse()
    {
        var config = new AppConfig();
        PointerConfig.UpdateEffects(config, null, e => e.LensShowsCursor = true);
        var back = ConfigStore.Decode(ConfigStore.Encode(config));
        Assert.True(PointerConfig.Effects(back, null).LensShowsCursor);
        Assert.Contains("\"lensShowsCursor\":true", ConfigStore.Encode(config).Replace(" ", "").Replace("\n", "").Replace("\r", ""));
    }

    [Fact]
    public void AMouseCanHaveItsOwnLensPointerChoice()
    {
        var config = new AppConfig();
        PointerConfig.UpdateEffects(config, DeviceKinds.IstPro, e => e.LensShowsCursor = true);
        Assert.True(PointerConfig.Effects(config, DeviceKinds.IstPro).LensShowsCursor);
        Assert.False(PointerConfig.Effects(config, DeviceKinds.MxMaster3S).LensShowsCursor);
        Assert.False(PointerConfig.SharedEffects(config).LensShowsCursor);
    }
}
