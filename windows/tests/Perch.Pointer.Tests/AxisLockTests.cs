using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

public class AxisLockTests
{
    [Fact]
    public void TheFirstDirectionHoldsUntilReleased()
    {
        var s = new ScrollSettings { Speed = 1, LockAxis = true, Horizontal = true };
        var c = new ScrollConverter();
        Assert.Equal((0, 10), c.Convert(1, 10, s));
        Assert.Equal((0, 0), c.Convert(20, 0, s));          // a sideways swerve stays out
        c.Unlock();
        Assert.Equal((20, 0), c.Convert(20, 1, s));
        s.LockAxis = false;
        Assert.Equal((3, 4), c.Convert(3, 4, s));
    }
}
