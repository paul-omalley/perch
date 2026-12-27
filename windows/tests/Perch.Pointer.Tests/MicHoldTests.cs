using Perch.Pointer.Core.Audio;
using Xunit;

namespace Perch.Pointer.Tests;

public class MicHoldTests
{
    [Fact]
    public void TalkRestsMutedAndMuteRestores()
    {
        var hold = new MicHold();
        Assert.True(hold.Down(MicHoldKind.Mute, "a", currentlyMuted: false, 0));
        Assert.False(hold.Up("a"));                       // was live before, so live again
        Assert.False(hold.Down(MicHoldKind.Talk, "b", true, 0));
        Assert.True(hold.Down(MicHoldKind.Mute, "a", false, 0));
        Assert.False(hold.Up("a"));
        Assert.True(hold.Up("b"));
        Assert.Null(hold.Up("b"));
    }

    [Fact]
    public void ForgetDropsTalkOnlyBetweenHolds()
    {
        var hold = new MicHold();
        hold.Down(MicHoldKind.Talk, "a", true, 0);
        hold.Forget();
        Assert.True(hold.TalkUsed);
        hold.Up("a");
        hold.Forget();
        hold.Down(MicHoldKind.Mute, "b", false, 0);
        Assert.False(hold.Up("b"));                       // another microphone, live before, live again
    }

    [Fact]
    public void ALostReleaseEndsMuted()
    {
        var hold = new MicHold();
        Assert.Null(hold.Abort());
        hold.Down(MicHoldKind.Mute, "a", false, 0);
        Assert.True(hold.Abort());
        Assert.Null(hold.Up("a"));                        // the late release changes nothing
        var talk = new MicHold();
        talk.Down(MicHoldKind.Talk, "b", false, 10);
        Assert.Null(talk.Tick(10 + MicHold.MaxHoldSeconds));
        Assert.True(talk.Tick(11 + MicHold.MaxHoldSeconds));
        Assert.False(talk.Holding);
    }
}
