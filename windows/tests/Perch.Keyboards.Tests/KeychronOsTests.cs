using Perch.Keyboards.Core;
using Xunit;

namespace Perch.Keyboards.Tests;

public class KeychronOsTests
{
    private static readonly ViaCustomKeycode[] Custom =
    {
        new() { Name = "Left Option", ShortName = "LOpt", Title = "[KC_LOPTN] Left Option" }, new() { Name = "Right Option", ShortName = "ROpt" },
        new() { Name = "Left Command", ShortName = "LCmd" }, new() { Name = "Right Command", ShortName = "RCmd" },
        new() { Name = "Mission Control", ShortName = "MCtl" }, new() { Name = "Launchpad", ShortName = "LPad" }, new() { Name = "Task View", ShortName = "Task" },
    };

    private static Dictionary<int, ushort> Mods => KeychronOs.MacModifierIndexes(Custom);

    [Fact]
    public void TheDefaultLayerIsReadFromTheReply()
    {
        Assert.Equal(0xA3, KeychronOs.RequestDefaultLayer()[0]);
        Assert.Equal(2, KeychronOs.ParseDefaultLayer(Via.Pad(0xA3, 2)));
        Assert.Null(KeychronOs.ParseDefaultLayer(Via.Pad(0xA2, 2)));
    }

    [Fact]
    public void LayersPairUpOnlyOnAFourLayerBoard()
    {
        Assert.Equal(2, KeychronOs.Partner(0, 4)); Assert.Equal(1, KeychronOs.Partner(3, 4));
        Assert.Null(KeychronOs.Partner(0, 3)); Assert.Null(KeychronOs.Partner(4, 5));
        Assert.Equal("Windows", KeychronOs.Name(2, 4)); Assert.Equal("Mac Fn", KeychronOs.Name(1, 4));
    }

    [Fact]
    public void TheFourOptionAndCommandKeysAreFoundByName()
    {
        Assert.Equal(new Dictionary<int, ushort> { [0] = 0x00E2, [1] = 0x00E6, [2] = 0x00E3, [3] = 0x00E7 }, Mods);
    }

    [Fact]
    public void MacModifiersBecomeStandardKeysOtherCustomKeysAreLeftAlone()
    {
        Assert.Equal((ushort)0x00E2, KeychronOs.Mirrored(0x7E00, 0, 4, Mods));
        Assert.Equal((ushort)0x00E7, KeychronOs.Mirrored(0x7E03, 0, 4, Mods));
        Assert.Null(KeychronOs.Mirrored(0x7E04, 0, 4, Mods));
    }

    [Fact]
    public void LayerKeysPointAtTheOtherSystemsLayers()
    {
        Assert.Equal((ushort)0x5223, KeychronOs.Mirrored(0x5221, 0, 4, Mods));    // MO(1) -> MO(3)
        Assert.Equal((ushort)0x5221, KeychronOs.Mirrored(0x5223, 2, 4, Mods));    // MO(3) -> MO(1)
        Assert.Equal((ushort)0x5262, KeychronOs.Mirrored(0x5260, 0, 4, Mods));    // TG(0) -> TG(2)
        Assert.Equal((ushort)0x4304, KeychronOs.Mirrored(0x4104, 0, 4, Mods));    // LT(1, A) -> LT(3, A)
        Assert.Equal((ushort)0x5061, KeychronOs.Mirrored(0x5021, 0, 4, Mods));    // LM(1, ctrl) -> LM(3, ctrl)
        Assert.Equal((ushort)0x5223, KeychronOs.Mirrored(0x5223, 0, 4, Mods));    // a Windows layer named from a Mac layer stays
        Assert.Equal((ushort)0x52A4, KeychronOs.Mirrored(0x52A4, 0, 4, Mods));    // one-shot Alt is not a layer
    }

    [Fact]
    public void OrdinaryKeysAreCopiedAsTheyAre()
    {
        foreach (ushort c in new ushort[] { 0x0000, 0x0001, 0x0004, 0x00E0, 0x0806, 0x2804, 0x7700, 0x7C77 })
            Assert.Equal(c, KeychronOs.Mirrored(c, 0, 4, Mods));
    }

    [Fact]
    public void APlanListsOnlyWhatDiffers()
    {
        var map = new ViaKeymap(4, 1, 4);
        // Mac layer: LCtrl, Option (custom), Command (custom), MO(1). Windows layer as Keychron ships it: LCtrl, Win, Alt, MO(3).
        var mac = new ushort[] { 0x00E0, 0x7E00, 0x7E02, 0x5221 };
        var win = new ushort[] { 0x00E0, 0x00E3, 0x00E2, 0x5223 };
        for (var c = 0; c < 4; c++) { map.Set(mac[c], 0, 0, c); map.Set(win[c], 2, 0, c); }
        var plan = KeychronOs.Plan(map, 0, Mods);
        Assert.Equal(new[] { new KeychronOs.Change(2, 0, 1, 0x00E2), new KeychronOs.Change(2, 0, 2, 0x00E3) }, plan);
        Assert.Empty(KeychronOs.Plan(map, 4, Mods));
    }
}
