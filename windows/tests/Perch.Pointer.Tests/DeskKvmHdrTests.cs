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
        public DeskKvmMonitorSnapshot? Read(string displayId) => Monitor;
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

    [Fact]
    public void HdrIsPartOfTheMonitorsJson()
    {
        Assert.True(Locked.Monitor.ToJson()["hdr"]!.GetValue<bool>());
        Assert.True(DeskKvmMonitorSnapshot.FromJson(Locked.Monitor.ToJson())!.Hdr);
    }
}
