using System.Text.Json;
using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

public class KeepAwakeRestoreTests
{
    private static readonly DateTime Now = new(2026, 10, 23, 12, 0, 0);

    [Fact]
    public void AQuickRestartPutsItBack()
    {
        var untilOff = new KeepAwakeRecord { LastSeen = Now.AddSeconds(-120) };
        Assert.Equal(new KeepAwakeRestorePlan(KeepAwakeRestoreKind.Manual), KeepAwakeRestore.Plan(untilOff, Now));
        var timed = new KeepAwakeRecord { EndsAt = Now.AddSeconds(1800), LastSeen = Now.AddSeconds(-300) };
        Assert.Equal(new KeepAwakeRestorePlan(KeepAwakeRestoreKind.Manual, Seconds: 1800), KeepAwakeRestore.Plan(timed, Now));
        var app = new KeepAwakeRecord { App = "Keynote", LastSeen = Now.AddSeconds(-30) };
        Assert.Equal(new KeepAwakeRestorePlan(KeepAwakeRestoreKind.App, App: "Keynote"), KeepAwakeRestore.Plan(app, Now));
    }

    [Fact]
    public void ALongGapOrNothingStartsOff()
    {
        Assert.Null(KeepAwakeRestore.Plan(null, Now));
        Assert.Null(KeepAwakeRestore.Plan(new KeepAwakeRecord { LastSeen = Now.AddMinutes(-16) }, Now));                  // beyond 15 minutes
        Assert.Equal(new KeepAwakeRestorePlan(KeepAwakeRestoreKind.Manual), KeepAwakeRestore.Plan(new KeepAwakeRecord { LastSeen = Now.AddMinutes(-14) }, Now));
    }

    [Fact]
    public void ATimerThatHasRunOutIsNotRestored()
    {
        Assert.Null(KeepAwakeRestore.Plan(new KeepAwakeRecord { EndsAt = Now.AddSeconds(-10), LastSeen = Now.AddSeconds(-60) }, Now));
        Assert.Null(KeepAwakeRestore.Plan(new KeepAwakeRecord { EndsAt = Now.AddSeconds(1), LastSeen = Now.AddSeconds(-60) }, Now));
    }

    [Fact]
    public void AClockSetBackwardsIsNotTrusted() =>
        Assert.Null(KeepAwakeRestore.Plan(new KeepAwakeRecord { LastSeen = Now.AddHours(1) }, Now));

    [Fact]
    public void RecordRoundTrips()
    {
        var r = new KeepAwakeRecord { App = "Zoom", EndsAt = Now.AddSeconds(60), LastSeen = Now };
        var back = JsonSerializer.Deserialize<KeepAwakeRecord>(JsonSerializer.Serialize(r))!;
        Assert.Equal(r.App, back.App);
        Assert.Equal(r.EndsAt, back.EndsAt);
        Assert.Equal(r.LastSeen, back.LastSeen);
    }
}
