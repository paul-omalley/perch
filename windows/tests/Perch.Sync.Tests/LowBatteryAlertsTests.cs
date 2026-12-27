using Perch.Sync.Core;
using Xunit;

public class LowBatteryAlertsTests
{
    [Fact]
    public void SaysItOnceAtEachLevelUntilCharged()
    {
        Assert.Equal((0, false), LowBatteryAlerts.Next(0, 21, false));
        Assert.Equal((20, true), LowBatteryAlerts.Next(0, 20, false));
        Assert.Equal((20, false), LowBatteryAlerts.Next(20, 15, false));
        Assert.Equal((10, true), LowBatteryAlerts.Next(20, 9, false));
        Assert.Equal((10, false), LowBatteryAlerts.Next(10, 5, false));
        Assert.Equal((10, false), LowBatteryAlerts.Next(10, 25, false));      // hovering below 30 does not re-arm
        Assert.Equal((0, false), LowBatteryAlerts.Next(10, 5, true));
        Assert.Equal((0, false), LowBatteryAlerts.Next(20, 30, false));
    }

    [Fact]
    public void IsOffUntilSwitchedOn()
    {
        var folder = Path.Combine(Path.GetTempPath(), "perch-battery-" + Guid.NewGuid().ToString("N"));
        try
        {
            Assert.False(LowBatteryAlerts.Note(folder, "m", 5, false));
            LowBatteryAlerts.SetEnabled(folder, true);
            Assert.True(LowBatteryAlerts.Note(folder, "m", 5, false));
            Assert.False(LowBatteryAlerts.Note(folder, "m", 4, false));
        }
        finally { if (Directory.Exists(folder)) Directory.Delete(folder, true); }
    }
}
