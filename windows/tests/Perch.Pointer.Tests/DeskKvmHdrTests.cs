using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

public class DeskKvmHdrTests
{
    private sealed class Locked : IDdcMonitorBridge
    {
        public IReadOnlyList<DeskKvmMonitorSnapshot> ReadMonitors() => new[] { Monitor };
        public static readonly DeskKvmMonitorSnapshot Monitor = new("a", "OLED", true, true, 100, 80, Hdr: true);
        public bool SetBrightness(string displayId, int percent) => true;
        public bool SetContrast(string displayId, int percent) => true;
        public bool SetInput(string displayId, int inputCode) => true;
        public DdcCheck? Check(string displayId, byte vcpCode, int wantedPercent) => DdcCheck.From(wantedPercent, 100, 100);
    }

    [Fact]
    public async Task AWriteTheMonitorIgnoresIsNotReportedAsDone()
    {
        var executor = new DeskKvmExecutor(new Locked(), (_, _, _) => Task.FromResult((true, "")));
        var result = await executor.SetBrightnessAsync(60, null, new[] { Locked.Monitor });
        Assert.False(result.Ok);
        Assert.Equal("OLED didn't take the brightness change (HDR is on, which usually locks it).", result.Message);
        Assert.Equal(100, result.Updated[0].Brightness);
    }

    [Theory]
    [InlineData(35, 4, 10, true)]       // a coarse monitor: 35% is step 4, which reads back as 40%
    [InlineData(35, 10, 10, false)]
    [InlineData(60, 61, 100, true)]
    [InlineData(60, 100, 100, false)]
    public void AValueIsComparedInTheMonitorsOwnSteps(int wanted, int raw, int max, bool took) =>
        Assert.Equal(took, DdcCheck.From(wanted, raw, max).Took);

    [Fact]
    public void HdrIsPartOfTheMonitorsJson()
    {
        Assert.True(Locked.Monitor.ToJson()["hdr"]!.GetValue<bool>());
        Assert.True(DeskKvmMonitorSnapshot.FromJson(Locked.Monitor.ToJson())!.Hdr);
    }
}
