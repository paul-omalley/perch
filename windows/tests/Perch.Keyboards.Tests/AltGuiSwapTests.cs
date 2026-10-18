using Perch.Keyboards.Core;
using Xunit;

namespace Perch.Keyboards.Tests;

public class AltGuiSwapTests
{
    [Fact]
    public void PlainModifiersTradePlaces()
    {
        Assert.Equal(0x00E3, QmkKeycode.SwappingAltGui(0x00E2));
        Assert.Equal(0x00E2, QmkKeycode.SwappingAltGui(0x00E3));
        Assert.Equal(0x00E7, QmkKeycode.SwappingAltGui(0x00E6));
        Assert.Equal(0x00E6, QmkKeycode.SwappingAltGui(0x00E7));
        Assert.Equal(0x00E0, QmkKeycode.SwappingAltGui(0x00E0));
        Assert.Equal(0x0004, QmkKeycode.SwappingAltGui(0x0004));
    }

    [Fact]
    public void ModifiersInsideOtherCodesSwapToo()
    {
        Assert.Equal(0x0104, QmkKeycode.SwappingAltGui(0x0104));
        Assert.Equal(0x0804, QmkKeycode.SwappingAltGui(0x0404));
        Assert.Equal(0x0404, QmkKeycode.SwappingAltGui(0x0804));
        Assert.Equal(0x1804, QmkKeycode.SwappingAltGui(0x1404));
        Assert.Equal(0x0C04, QmkKeycode.SwappingAltGui(0x0C04));
        Assert.Equal(0x2804, QmkKeycode.SwappingAltGui(0x2404));
        Assert.Equal(0x52A8, QmkKeycode.SwappingAltGui(0x52A4));
        Assert.Equal(0x5028, QmkKeycode.SwappingAltGui(0x5024));
    }

    [Fact]
    public void SwappingTwiceIsTheIdentity()
    {
        for (var code = 0; code < 0x7F00; code += 7)
            Assert.Equal((ushort)code, QmkKeycode.SwappingAltGui(QmkKeycode.SwappingAltGui((ushort)code)));
    }

    [Fact]
    public void OtherRangesAreUntouched()
    {
        foreach (ushort c in new ushort[] { 0x7700, 0x7C77, 0x5220, 0x4204, 0x7E0D, 0x3252 }) Assert.Equal(c, QmkKeycode.SwappingAltGui(c));
    }
}
