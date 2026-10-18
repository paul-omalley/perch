using Perch.Touchpad.Core;
using Xunit;

namespace Perch.Touchpad.Tests;

public class SystemGestureAndPolicyTests
{
    private static IReadOnlySet<TouchpadGesture> Bound(params TouchpadGesture[] g) => new HashSet<TouchpadGesture>(g);
    private static IReadOnlyDictionary<string, int> Settings(params (string, int)[] pairs) => pairs.ToDictionary(p => p.Item1, p => p.Item2);

    [Fact]
    public void ABoundThreeFingerSwipeOverlapsWindowsWhenWindowsHasItOn()
    {
        var bound = Bound(TouchpadGesture.ThreeFingerSwipeLeft);
        Assert.Single(TouchpadSystemGestures.Conflicts(bound, Settings(("ThreeFingerSlideEnabled", 1))));
        Assert.Empty(TouchpadSystemGestures.Conflicts(bound, Settings(("ThreeFingerSlideEnabled", 0))));
        Assert.Empty(TouchpadSystemGestures.Conflicts(bound, Settings()));
    }

    [Fact]
    public void ASwipeWithAnotherNumberOfFingersIsNoOverlap()
    {
        Assert.Empty(TouchpadSystemGestures.Conflicts(Bound(TouchpadGesture.ThreeFingerSwipeUp), Settings(("FourFingerSlideEnabled", 1))));
        Assert.Empty(TouchpadSystemGestures.Conflicts(Bound(TouchpadGesture.FourFingerSwipeUp), Settings(("ThreeFingerSlideEnabled", 1))));
    }

    [Fact]
    public void ATapIsNotComparedWithASwipe()
    {
        Assert.Empty(TouchpadSystemGestures.Conflicts(Bound(TouchpadGesture.ThreeFingerTap), Settings(("ThreeFingerSlideEnabled", 1))));
        Assert.Empty(TouchpadSystemGestures.Conflicts(Bound(TouchpadGesture.ThreeFingerSwipeLeft), Settings(("ThreeFingerTapEnabled", 1))));
    }

    [Fact]
    public void FourFingerSwipesAndTapsAreCheckedAgainstTheirOwnSettings()
    {
        Assert.Single(TouchpadSystemGestures.Conflicts(Bound(TouchpadGesture.FourFingerSwipeRight), Settings(("FourFingerSlideEnabled", 2))));
        Assert.Single(TouchpadSystemGestures.Conflicts(Bound(TouchpadGesture.FourFingerTap), Settings(("FourFingerTapEnabled", 1))));
        Assert.Single(TouchpadSystemGestures.Conflicts(Bound(TouchpadGesture.ThreeFingerTap), Settings(("ThreeFingerTapEnabled", 3))));
        Assert.Empty(TouchpadSystemGestures.Conflicts(Bound(TouchpadGesture.ThreeFingerTap), Settings(("ThreeFingerTapEnabled", 0))));
    }

    [Fact]
    public void ATwoFingerTapOverlapsTheWindowsRightClickTap()
    {
        Assert.Single(TouchpadSystemGestures.Conflicts(Bound(TouchpadGesture.TwoFingerTap), Settings(("TwoFingerTapEnabled", 1))));
        Assert.Empty(TouchpadSystemGestures.Conflicts(Bound(TouchpadGesture.TwoFingerTap), Settings(("TwoFingerTapEnabled", 0))));
        Assert.Empty(TouchpadSystemGestures.Conflicts(Bound(TouchpadGesture.TwoFingerTap), Settings(("TapsEnabled", 1))));
    }

    [Fact]
    public void ACornerTapOverlapsTapToClickAndOnlyThat()
    {
        var bound = Bound(TouchpadGesture.CornerTapBottomRight);
        Assert.Single(TouchpadSystemGestures.Conflicts(bound, Settings(("TapsEnabled", 1))));
        Assert.Empty(TouchpadSystemGestures.Conflicts(bound, Settings(("TapsEnabled", 0))));
        Assert.Empty(TouchpadSystemGestures.Conflicts(bound, Settings(("RightClickZoneEnabled", 1))));
        Assert.Single(TouchpadSystemGestures.Conflicts(Bound(TouchpadGesture.CornerTapTopLeft), Settings(("TapsEnabled", 1))));
    }

    [Fact]
    public void AFiveFingerTapHasNoWindowsCounterpart() =>
        Assert.Empty(TouchpadSystemGestures.Conflicts(Bound(TouchpadGesture.FiveFingerTap), Settings(TouchpadSystemGestures.ValueNames.Select(n => (n, 1)).ToArray())));

    [Fact]
    public void NothingBoundMeansNothingToWarnAbout() =>
        Assert.Empty(TouchpadSystemGestures.Conflicts(Bound(), Settings(TouchpadSystemGestures.ValueNames.Select(n => (n, 1)).ToArray())));

    [Fact]
    public void AMasterSwitchThatIsOffTurnsThatFingerCountsSwipesOff()
    {
        var bound = Bound(TouchpadGesture.ThreeFingerSwipeUp);
        Assert.Empty(TouchpadSystemGestures.Conflicts(bound, Settings(("ThreeFingerSlideEnabled", 1), ("ThreeFingerGestureEnabled", 0))));
        Assert.Single(TouchpadSystemGestures.Conflicts(bound, Settings(("ThreeFingerSlideEnabled", 1), ("ThreeFingerGestureEnabled", 1))));
    }

    [Fact]
    public void EveryOverlapIsAFullSentenceInAustralianEnglishWithoutDashes()
    {
        var all = Bound(TouchpadGestures.All.ToArray());
        var lines = TouchpadSystemGestures.Conflicts(all, Settings(TouchpadSystemGestures.ValueNames.Select(n => (n, 2)).ToArray()));
        Assert.Equal(6, lines.Count);
        Assert.All(lines, l => { Assert.StartsWith("Windows ", l); Assert.EndsWith(".", l); Assert.DoesNotContain("\u2014", l); });
        Assert.Contains(lines, l => l.Contains("notification centre"));
    }

    [Fact]
    public void TheSettingsPageOpensTheWindowsTouchpadSettings()
    {
        Assert.Equal("ms-settings:devices-touchpad", TouchpadSystemGestures.SettingsUri);
        Assert.StartsWith("Software\\Microsoft\\Windows\\CurrentVersion\\PrecisionTouchPad", TouchpadSystemGestures.RegistryPath);
    }

    // ---- when the pad is read, and what the status says

    [Theory]
    [InlineData(true, true, false, false, true)]       // a gesture is bound and Perch is running
    [InlineData(true, true, true, false, false)]       // paused
    [InlineData(true, false, false, false, false)]     // nothing bound
    [InlineData(true, false, false, true, true)]       // the page is open for a test
    [InlineData(true, true, true, true, true)]         // paused, but the page is open: the test strip still works
    [InlineData(false, true, false, true, false)]      // no pad at all
    public void TheRawInputRegistrationExistsOnlyWhileNeeded(bool pad, bool bound, bool paused, bool page, bool expected) =>
        Assert.Equal(expected, TouchpadPolicy.ShouldListen(pad, bound, paused, page));

    [Theory]
    [InlineData(true, false, true)]
    [InlineData(true, true, false)]
    [InlineData(false, false, false)]
    public void AGestureIsOnlySentWhileBoundAndNotPaused(bool bound, bool paused, bool expected) =>
        Assert.Equal(expected, TouchpadPolicy.ShouldFire(bound, paused));

    [Fact]
    public void TheStatusFollowsWhatIsGoingOn()
    {
        Assert.Equal(TouchpadStatus.NotFound, TouchpadPolicy.Status(false, true, false, null));
        Assert.Equal(TouchpadStatus.Off, TouchpadPolicy.Status(true, false, false, null));
        Assert.Equal(TouchpadStatus.Paused, TouchpadPolicy.Status(true, true, true, null));
        Assert.Equal(TouchpadStatus.Watching, TouchpadPolicy.Status(true, true, false, null));
        Assert.Equal(TouchpadStatus.Problem, TouchpadPolicy.Status(true, true, false, "layout"));
        Assert.Equal("Watching", TouchpadPolicy.Label(TouchpadStatus.Watching));
        Assert.Equal("Off", TouchpadPolicy.Label(TouchpadStatus.Off));
        Assert.Equal("Not found", TouchpadPolicy.Label(TouchpadStatus.NotFound));
    }
}
