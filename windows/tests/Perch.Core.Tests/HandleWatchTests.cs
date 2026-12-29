using Perch.Core.Diagnostics;
using Xunit;

namespace Perch.Core.Tests;

public class HandleWatchTests
{
    [Fact]
    public void QuietBelowTheFirstThreshold() => Assert.False(new HandleWatch().Note(499, 60, 499, 60));

    [Fact]
    public void ABurstAlreadyReleasedIsSeenThroughThePeak() => Assert.True(new HandleWatch().Note(52, 51, 2492, 60));

    [Fact]
    public void EachThresholdIsReportedOnce()
    {
        var watch = new HandleWatch();
        Assert.True(watch.Note(600, 0, 600, 0));
        Assert.False(watch.Note(700, 0, 700, 0));
        Assert.True(watch.Note(52, 0, 10000, 0));
        Assert.False(watch.Note(10000, 0, 10000, 0));
    }
}
