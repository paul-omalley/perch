using Perch.Core.Devices;
using Xunit;

namespace Perch.Core.Tests;

public class DeviceNoticeTextTests
{
    [Fact]
    public void ANewMouseSaysWhoMadeItHowManyButtonsAndTheWheel()
    {
        var text = DeviceNoticeText.MouseBody("ELECOM", 8, true);
        Assert.StartsWith("ELECOM · 8 buttons · scroll wheel.", text);
        Assert.Contains("ignore it", text);
    }

    [Fact]
    public void OneButtonIsSingularAndNoWheelIsLeftOut()
    {
        var text = DeviceNoticeText.MouseBody("Acme", 1, false);
        Assert.StartsWith("Acme · 1 button.", text);
        Assert.DoesNotContain("wheel", text);
    }

    [Fact]
    public void AMouseWithNoMakerSaysSo()
    {
        Assert.StartsWith("Unknown maker · 3 buttons", DeviceNoticeText.MouseBody("  ", 3, true));
        Assert.StartsWith("Unknown maker · 3 buttons", DeviceNoticeText.MouseBody(null, 3, true));
    }

    [Fact]
    public void TheIgnoredLinkCountsAndPluralises()
    {
        Assert.Equal("1 ignored device: offer again", DeviceNoticeText.IgnoredLink(1));
        Assert.Equal("3 ignored devices: offer again", DeviceNoticeText.IgnoredLink(3));
    }

    [Fact]
    public void TheHeadingsAreTheMacsWords()
    {
        Assert.Equal("New mouse found", DeviceNoticeText.NewMouseHeading);
        Assert.Equal("New keyboard found", DeviceNoticeText.NewKeyboardHeading);
        Assert.Contains("VIA definition", DeviceNoticeText.KeyboardBody);
    }
}
