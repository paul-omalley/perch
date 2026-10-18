using Perch.Touchpad.Core;
using Xunit;

namespace Perch.Touchpad.Tests;

/// <summary>Synthetic frames: fingers that go down, move in a straight line, and lift. No pad needed. A port of the Mac's tests.</summary>
internal sealed record Touch(int Id, (double X, double Y) From, (double X, double Y) To, double Down, double Up, double Size = 0.5)
{
    public static Touch At(int id, (double, double) from, double up, (double, double)? to = null, double down = 0, double size = 0.5) =>
        new(id, from, to ?? from, down, up, size);
}

internal static class Synth
{
    public static List<TouchpadFrame> Frames(IReadOnlyList<Touch> touches, double step = 0.008)
    {
        var end = touches.Max(t => t.Up) + 0.1;
        var output = new List<TouchpadFrame>();
        var time = 0.0;
        while (time <= end)
        {
            var fingers = new List<TouchpadFinger>();
            foreach (var touch in touches)
            {
                if (time >= touch.Down - 1e-9 && time < touch.Up - 1e-9)
                {
                    var p = touch.Up > touch.Down ? (time - touch.Down) / (touch.Up - touch.Down) : 0;
                    fingers.Add(new TouchpadFinger(touch.Id, touch.From.X + (touch.To.X - touch.From.X) * p, touch.From.Y + (touch.To.Y - touch.From.Y) * p, true, touch.Size));
                }
                else if (time >= touch.Up - 1e-9 && time < touch.Up + step)
                {
                    // The pad reports a lift as a contact with its tip switch off for a frame before it goes.
                    fingers.Add(new TouchpadFinger(touch.Id, touch.To.X, touch.To.Y, false, touch.Size));
                }
            }
            output.Add(new TouchpadFrame(time, fingers));
            time += step;
        }
        return output;
    }

    public static List<TouchpadGesture> Run(IReadOnlyList<Touch> touches, TouchpadSettings? settings = null)
    {
        var r = new TouchpadRecogniser(settings ?? new TouchpadSettings());
        return Frames(touches).SelectMany(f => r.Process(f)).Select(e => e.Gesture).ToList();
    }

    /// <summary>N fingers side by side in the middle of the pad, all moving by (dx, dy) over <paramref name="duration"/>.</summary>
    public static List<Touch> Group(int n, double dx = 0, double dy = 0, double duration = 0.12, double down = 0, int idBase = 1) =>
        Enumerable.Range(0, n).Select(i =>
        {
            double x = 0.35 + 0.1 * i, y = 0.5;
            return new Touch(idBase + i, (x, y), (x + dx, y + dy), down, down + duration);
        }).ToList();

    public static List<Touch> Join(params IEnumerable<Touch>[] parts) => parts.SelectMany(p => p).ToList();
}

public class RecogniserTests
{
    private static List<TouchpadGesture> Run(IReadOnlyList<Touch> t, TouchpadSettings? s = null) => Synth.Run(t, s);
    private static List<Touch> Group(int n, double dx = 0, double dy = 0, double duration = 0.12, double down = 0, int idBase = 1) => Synth.Group(n, dx, dy, duration, down, idBase);
    private static Touch At(int id, (double, double) from, double up, (double, double)? to = null, double down = 0, double size = 0.5) => Touch.At(id, from, up, to, down, size);

    private static void AssertGestures(IEnumerable<TouchpadGesture> actual, params TouchpadGesture[] expected) => Assert.Equal(expected, actual.ToArray());

    // ---- Taps

    [Fact] public void AQuickTapWithTwoFingersIsATwoFingerTap() => AssertGestures(Run(Group(2, duration: 0.08)), TouchpadGesture.TwoFingerTap);
    [Fact] public void AQuickTapWithThreeFingersIsAThreeFingerTap() => AssertGestures(Run(Group(3, duration: 0.08)), TouchpadGesture.ThreeFingerTap);
    [Fact] public void AQuickTapWithFourFingersIsAFourFingerTap() => AssertGestures(Run(Group(4, duration: 0.08)), TouchpadGesture.FourFingerTap);
    [Fact] public void AQuickTapWithFiveFingersIsAFiveFingerTap() => AssertGestures(Run(Group(5, duration: 0.08)), TouchpadGesture.FiveFingerTap);

    [Fact]
    public void ATapFiresWhenTheLastFingerLiftsNotBefore()
    {
        var r = new TouchpadRecogniser();
        var events = new List<TouchpadGestureEvent>();
        foreach (var f in Synth.Frames(Group(3, duration: 0.1)))
        {
            events.AddRange(r.Process(f));
            if (f.Time < 0.1) Assert.Empty(events);
        }
        Assert.Single(events);
        Assert.InRange(events[0].Time, 0.1, 0.12);
    }

    [Fact]
    public void FingersCanLiftALittleApartAndItIsStillOneTap() =>
        AssertGestures(Run(new[] { At(1, (0.4, 0.5), 0.08), At(2, (0.5, 0.5), 0.11), At(3, (0.6, 0.5), 0.14) }), TouchpadGesture.ThreeFingerTap);

    [Fact] public void ATouchThatLastsTooLongIsNotATap() => Assert.Empty(Run(Group(3, duration: 0.6)));

    [Fact]
    public void TheTapTimeIsASetting()
    {
        AssertGestures(Run(Group(3, duration: 0.4), new TouchpadSettings { TapTime = 0.5 }), TouchpadGesture.ThreeFingerTap);
        Assert.Empty(Run(Group(3, duration: 0.2), new TouchpadSettings { TapTime = 0.1 }));
    }

    [Fact] public void FingersThatMoveTooFarAreNotTapping() => Assert.Empty(Run(Group(3, dx: 0.05, duration: 0.15)));

    [Fact]
    public void FingersThatLandWellApartInTimeAreNotATap() =>
        Assert.Empty(Run(new[] { At(1, (0.4, 0.5), 0.2), At(2, (0.5, 0.5), 0.2, down: 0.16), At(3, (0.6, 0.5), 0.2, down: 0.17) }));

    [Fact] public void OneFingerTappedInTheMiddleOfThePadIsLeftToWindows() => Assert.Empty(Run(new[] { At(1, (0.5, 0.5), 0.07) }));

    [Fact]
    public void AFingerThatIsNotTouchingIsNotATouch()
    {
        var r = new TouchpadRecogniser();
        var hover = new TouchpadFrame(0, new[] { new TouchpadFinger(1, 0.5, 0.5, false), new TouchpadFinger(2, 0.6, 0.5, false) });
        Assert.Empty(r.Process(hover));
        Assert.Equal(0, r.FingerCount);
    }

    // ---- Corner taps

    [Fact]
    public void ATapInEachCornerIsThatCornersTap()
    {
        AssertGestures(Run(new[] { At(1, (0.05, 0.05), 0.07) }), TouchpadGesture.CornerTapBottomLeft);
        AssertGestures(Run(new[] { At(1, (0.95, 0.05), 0.07) }), TouchpadGesture.CornerTapBottomRight);
        AssertGestures(Run(new[] { At(1, (0.05, 0.95), 0.07) }), TouchpadGesture.CornerTapTopLeft);
        AssertGestures(Run(new[] { At(1, (0.95, 0.95), 0.07) }), TouchpadGesture.CornerTapTopRight);
    }

    [Fact]
    public void ATapOnAnEdgeButNotInACornerIsNotACornerTap()
    {
        Assert.Empty(Run(new[] { At(1, (0.05, 0.5), 0.07) }));
        Assert.Empty(Run(new[] { At(1, (0.5, 0.95), 0.07) }));
    }

    [Fact]
    public void TheCornerSizeIsASetting()
    {
        var touch = new[] { At(1, (0.3, 0.3), 0.07) };
        Assert.Empty(Run(touch));
        AssertGestures(Run(touch, new TouchpadSettings { CornerSize = 0.35 }), TouchpadGesture.CornerTapBottomLeft);
        Assert.Empty(Run(new[] { At(1, (0.1, 0.1), 0.07) }, new TouchpadSettings { CornerSize = 0.05 }));
    }

    [Fact] public void ASlowDragOutOfACornerIsNotATap() => Assert.Empty(Run(new[] { At(1, (0.05, 0.05), 0.6, (0.3, 0.2)) }));
    [Fact] public void AShortSlideInACornerIsNotATap() => Assert.Empty(Run(new[] { At(1, (0.05, 0.05), 0.1, (0.12, 0.05)) }));
    [Fact] public void RestingAFingerInACornerForAWhileIsNotATap() => Assert.Empty(Run(new[] { At(1, (0.95, 0.05), 0.8) }));

    [Fact]
    public void ASecondFingerTurnsACornerTapIntoSomethingElse() =>
        AssertGestures(Run(new[] { At(1, (0.05, 0.05), 0.08), At(2, (0.5, 0.5), 0.08) }), TouchpadGesture.TwoFingerTap);

    // ---- Swipes

    [Fact]
    public void ThreeFingersSwipedInEachDirection()
    {
        AssertGestures(Run(Group(3, dy: 0.25)), TouchpadGesture.ThreeFingerSwipeUp);
        AssertGestures(Run(Group(3, dy: -0.25)), TouchpadGesture.ThreeFingerSwipeDown);
        AssertGestures(Run(Group(3, dx: -0.25)), TouchpadGesture.ThreeFingerSwipeLeft);
        AssertGestures(Run(Group(3, dx: 0.25)), TouchpadGesture.ThreeFingerSwipeRight);
    }

    [Fact]
    public void FourFingersSwipedInEachDirection()
    {
        AssertGestures(Run(Group(4, dy: 0.25)), TouchpadGesture.FourFingerSwipeUp);
        AssertGestures(Run(Group(4, dy: -0.25)), TouchpadGesture.FourFingerSwipeDown);
        AssertGestures(Run(Group(4, dx: -0.25)), TouchpadGesture.FourFingerSwipeLeft);
        AssertGestures(Run(Group(4, dx: 0.25)), TouchpadGesture.FourFingerSwipeRight);
    }

    [Fact]
    public void ASwipeFiresOnceWhileTheFingersAreStillMovingAndNotAgain()
    {
        var r = new TouchpadRecogniser();
        var times = new List<double>();
        foreach (var f in Synth.Frames(Group(3, dx: 0.6, duration: 0.5))) times.AddRange(r.Process(f).Select(e => e.Time));
        Assert.Single(times);
        Assert.True(times[0] < 0.3);       // well before the fingers lifted
    }

    [Fact]
    public void GoingBackTheOtherWayInTheSameTouchDoesNotFireASecondSwipe()
    {
        var touches = new List<Touch>();
        for (var i = 1; i <= 3; i++)
        {
            var x = 0.35 + 0.1 * (i - 1);
            // One finger's path in two legs: out to the right, then back again. The ids carry on across the legs.
            touches.Add(new Touch(i, (x, 0.5), (x + 0.3, 0.5), 0, 0.2));
            touches.Add(new Touch(i, (x + 0.3, 0.5), (x, 0.5), 0.2, 0.5));
        }
        AssertGestures(Run(touches), TouchpadGesture.ThreeFingerSwipeRight);
    }

    [Fact] public void AShortSwipeDoesNotFire() => Assert.Empty(Run(Group(3, dx: 0.07)));

    [Fact]
    public void TheSwipeDistanceIsASetting()
    {
        AssertGestures(Run(Group(3, dx: 0.07), new TouchpadSettings { SwipeDistance = 0.05 }), TouchpadGesture.ThreeFingerSwipeRight);
        Assert.Empty(Run(Group(3, dx: 0.25), new TouchpadSettings { SwipeDistance = 0.4 }));
    }

    [Fact] public void ADiagonalSwipeThatIsNotClearlyOneDirectionDoesNotFire() => Assert.Empty(Run(Group(3, dx: 0.25, dy: 0.22)));
    [Fact] public void AMostlySidewaysSwipeWithALittleDriftStillCountsAsSideways() => AssertGestures(Run(Group(3, dx: 0.3, dy: 0.06)), TouchpadGesture.ThreeFingerSwipeRight);

    [Fact]
    public void TwoFingersScrollingFireNothingHoweverFarTheyGo()
    {
        Assert.Empty(Run(Group(2, dy: 0.6, duration: 0.5)));
        Assert.Empty(Run(Group(2, dx: -0.6, duration: 0.5)));
    }

    [Fact] public void FiveFingersMovingTogetherAreNotAThreeOrFourFingerSwipe() => Assert.Empty(Run(Group(5, dx: 0.3)));

    [Fact]
    public void FingersClosingInOnEachOtherAPinchAreNotASwipe() =>
        Assert.Empty(Run(new[] { At(1, (0.2, 0.5), 0.3, (0.45, 0.5)), At(2, (0.8, 0.5), 0.3, (0.55, 0.5)), At(3, (0.5, 0.15), 0.3, (0.5, 0.45)) }));

    [Fact]
    public void APinchWhereOnlyOneFingerTravelsIsNotASwipe() =>
        Assert.Empty(Run(new[] { At(1, (0.3, 0.5), 0.3, (0.85, 0.5)), At(2, (0.5, 0.5), 0.3), At(3, (0.6, 0.5), 0.3) }));

    [Fact]
    public void FingersSpreadingApartAreNotASwipe() =>
        Assert.Empty(Run(new[]
        {
            At(1, (0.45, 0.5), 0.3, (0.2, 0.5)), At(2, (0.55, 0.5), 0.3, (0.8, 0.5)),
            At(3, (0.5, 0.45), 0.3, (0.5, 0.15)), At(4, (0.5, 0.55), 0.3, (0.5, 0.85)),
        }));

    [Fact]
    public void FingersLandingAMomentApartDoNotCountTheirApproachAsASwipe() =>
        // The third finger lands 0.2 s after the others have travelled; only movement with all three down counts.
        Assert.Empty(Run(new[] { At(1, (0.3, 0.5), 0.2, (0.45, 0.5)), At(2, (0.4, 0.5), 0.2, (0.55, 0.5)), At(3, (0.6, 0.5), 0.3, down: 0.2) }));

    [Fact]
    public void ASwipeIsNotAlsoATap() =>
        // A swipe of 0.06 with a loose distance setting would otherwise also be quick enough to be a tap.
        AssertGestures(Run(Group(3, dx: 0.06, duration: 0.1), new TouchpadSettings { TapTravel = 0.1, SwipeDistance = 0.05 }), TouchpadGesture.ThreeFingerSwipeRight);

    // ---- Palms

    [Fact]
    public void AHugeContactOnItsOwnIsIgnored()
    {
        Assert.Empty(Run(new[] { At(1, (0.5, 0.2), 0.07, size: 8) }));
        Assert.Empty(Run(new[] { At(1, (0.05, 0.05), 0.07, size: 8) }));
    }

    [Fact]
    public void APalmBesideTwoFingersDoesNotMakeItAThreeFingerTap() =>
        AssertGestures(Run(new[] { At(1, (0.4, 0.6), 0.08), At(2, (0.5, 0.6), 0.08), At(3, (0.5, 0.1), 0.08, size: 8) }), TouchpadGesture.TwoFingerTap);

    [Fact]
    public void ThePalmSizeIsASetting()
    {
        var touch = new[] { At(1, (0.05, 0.05), 0.07, size: 1.5) };
        AssertGestures(Run(touch), TouchpadGesture.CornerTapBottomLeft);
        Assert.Empty(Run(touch, new TouchpadSettings { PalmSize = 1.0 }));
    }

    [Fact]
    public void ThePalmSizeIsKeptInSizeUnitsOfTenMillimetres()
    {
        // The recogniser works in size units; the layout turns millimetres into them (10 mm is 1.0), so the default 3.0 is 30 mm.
        Assert.Equal(3.0, new TouchpadSettings().PalmSize);
        Assert.Equal(10.0, TouchpadLayout.MmPerSizeUnit);
    }

    [Fact]
    public void TheRecogniserReportsTheFingerCountAndTheBiggestContact()
    {
        var r = new TouchpadRecogniser();
        r.Process(new TouchpadFrame(0, new[] { new TouchpadFinger(1, 0.3, 0.5, true, 0.4), new TouchpadFinger(2, 0.5, 0.5, true, 9) }));
        Assert.Equal(1, r.FingerCount);
        Assert.Equal(9, r.LargestSize);
        r.Process(new TouchpadFrame(0.01, Array.Empty<TouchpadFinger>()));
        Assert.Equal(0, r.FingerCount);
    }

    [Fact]
    public void TheSameFingerIdTwiceInOneFrameCountsOnce()
    {
        var r = new TouchpadRecogniser();
        r.Process(new TouchpadFrame(0, new[] { new TouchpadFinger(1, 0.3, 0.5, true), new TouchpadFinger(1, 0.31, 0.5, true) }));
        Assert.Equal(1, r.FingerCount);
    }

    // ---- Debounce and reset

    [Fact] public void TwoTapsInQuickSuccessionAreOneGesture() =>
        AssertGestures(Run(Synth.Join(Group(3, duration: 0.05), Group(3, duration: 0.05, down: 0.1, idBase: 11))), TouchpadGesture.ThreeFingerTap);

    [Fact] public void ASecondTapAfterTheDebounceIsASecondGesture() =>
        AssertGestures(Run(Synth.Join(Group(3, duration: 0.05), Group(3, duration: 0.05, down: 0.6, idBase: 11))), TouchpadGesture.ThreeFingerTap, TouchpadGesture.ThreeFingerTap);

    [Fact] public void DifferentGesturesAreEachTheirOwnEventOnceTheDebounceHasPassed() =>
        AssertGestures(Run(Synth.Join(Group(2, duration: 0.05), Group(3, dx: 0.25, down: 0.5, idBase: 11))), TouchpadGesture.TwoFingerTap, TouchpadGesture.ThreeFingerSwipeRight);

    [Fact]
    public void TheDebounceIsASetting()
    {
        var touches = Synth.Join(Group(3, duration: 0.05), Group(3, duration: 0.05, down: 0.3, idBase: 11));
        AssertGestures(Run(touches, new TouchpadSettings { Debounce = 0.5 }), TouchpadGesture.ThreeFingerTap);
        AssertGestures(Run(touches, new TouchpadSettings { Debounce = 0.1 }), TouchpadGesture.ThreeFingerTap, TouchpadGesture.ThreeFingerTap);
    }

    [Fact]
    public void ResetForgetsATouchInProgress()
    {
        var r = new TouchpadRecogniser();
        // A swipe, stopped part-way and reset: when the same fingers appear again they are a fresh touch, not a continuation.
        foreach (var f in Synth.Frames(Group(3, dx: 0.5, duration: 0.5)).Take(10)) r.Process(f);
        Assert.Equal(3, r.FingerCount);
        r.Reset();
        Assert.Equal(0, r.FingerCount);
        AssertGestures(Synth.Frames(Group(3, duration: 0.08)).SelectMany(f => r.Process(f)).Select(e => e.Gesture), TouchpadGesture.ThreeFingerTap);
    }

    [Fact]
    public void AClockThatJumpsBackTheDeviceRestartedStartsClean()
    {
        var r = new TouchpadRecogniser();
        foreach (var f in Synth.Frames(Group(3, duration: 0.5)).Take(20)) r.Process(f);
        var later = Synth.Frames(Group(3, duration: 0.08)).Select(f => new TouchpadFrame(f.Time - 5, f.Fingers));
        AssertGestures(later.SelectMany(f => r.Process(f)).Select(e => e.Gesture), TouchpadGesture.ThreeFingerTap);
    }

    [Fact]
    public void FramesWithNoTouchesChangeNothing()
    {
        var r = new TouchpadRecogniser();
        for (var i = 0; i < 100; i++) Assert.Empty(r.Process(new TouchpadFrame(i * 0.01, Array.Empty<TouchpadFinger>())));
    }

    [Fact]
    public void ChangingTheSettingsOnTheRecogniserTakesEffectAtOnce()
    {
        var r = new TouchpadRecogniser();
        r.Settings = new TouchpadSettings { TapTime = 0.05 };
        Assert.Empty(Synth.Frames(Group(3, duration: 0.1)).SelectMany(f => r.Process(f)));
    }
}
