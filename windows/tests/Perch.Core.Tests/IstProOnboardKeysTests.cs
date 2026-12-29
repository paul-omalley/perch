using Perch.Core.Elecom;
using Xunit;

namespace Perch.Core.Tests;

public class IstProOnboardKeysTests
{
    [Theory]
    [InlineData(0x6A, 5)]
    [InlineData(0x13, 6)]
    [InlineData(0x91, 7)]
    public void TheStoredKeysAreButtonsSixToEight(int vk, int button) => Assert.Equal(button, IstProOnboardKeys.ButtonFor((ushort)vk));

    [Theory]
    [InlineData(0x41)]
    [InlineData(0x7C)]
    [InlineData(0x2A)]
    public void OtherKeysAreNotButtons(int vk) => Assert.Null(IstProOnboardKeys.ButtonFor((ushort)vk));
}