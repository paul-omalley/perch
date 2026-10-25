using Perch.Core.Tray;
using Xunit;

namespace Perch.Core.Tests;

public class TrayMenuTextTests
{
    [Fact]
    public void ADeviceLineShowsBatteryAndChargingLikeTheMacMenu()
    {
        Assert.Equal("MX Master 3S  80%", TrayMenuText.DeviceLine("MX Master 3S", 80, false));
        Assert.Equal("MX Master 3S  12% (charging)", TrayMenuText.DeviceLine("MX Master 3S", 12, true));
        Assert.Equal("ELECOM IST Pro", TrayMenuText.DeviceLine("ELECOM IST Pro", null, false));
        Assert.Equal("Odd", TrayMenuText.DeviceLine("Odd", 400, true));              // a nonsense level is not shown
    }

    [Fact]
    public void BreaksCanStartForTheMacsFiveLengths()
    {
        Assert.Equal(new[] { 5, 10, 15, 20, 30 }, TrayMenuText.BreakLengths);
        Assert.Equal("5 minutes", TrayMenuText.BreakLengthTitle(5));
        Assert.Equal("1 minute", TrayMenuText.BreakLengthTitle(1));
    }

    [Fact]
    public void StopAllMacrosIsOnlyOfferedWhenThereAreMacros()
    {
        Assert.False(TrayMenuText.OffersStopAllMacros(0));
        Assert.True(TrayMenuText.OffersStopAllMacros(1));
    }

    [Fact]
    public void ANewMouseLineAsksToSetItUp()
    {
        Assert.Equal("New mouse found: Razer Viper. Set up...", TrayMenuText.NewMouseLine("New mouse found: Razer Viper"));
        Assert.Equal("New mouse found: Razer Viper. Set up...", TrayMenuText.NewMouseLine("New mouse found: Razer Viper."));
    }

    [Theory]
    [InlineData("MouseAssistant", true)]
    [InlineData("MouseAssistantUi", true)]
    [InlineData("mouseassistantengine", true)]
    [InlineData("MouseWithoutBorders", false)]
    [InlineData("Perch", false)]
    public void OnlyMouseAssistantProcessesAreAskedToQuit(string name, bool expected) =>
        Assert.Equal(expected, TrayMenuText.IsMouseAssistantProcess(name));
}
