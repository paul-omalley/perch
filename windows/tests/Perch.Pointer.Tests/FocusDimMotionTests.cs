using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

/// <summary>Focus Dim keeping up with a moving window: glide or snap, crossing monitors, which pooled windows change, the update throttle, and the log line.</summary>
public class FocusDimMotionTests
{
    // Three monitors as on the PC that reported the problem: a 27 inch at left, a 3440x1440 ultrawide, a third at right.
    private static readonly (int X, int Y, int Width, int Height)[] Monitors =
    {
        (-2560, 0, 2560, 1440), (0, 0, 3440, 1440), (3440, 0, 1920, 1080),
    };

    // ---- glide or snap

    [Fact]
    public void FocusMovingToAnotherWindowGlidesWhenAnimationIsOn()
    {
        Assert.Equal(FocusDimMotion.Move.Glide, FocusDimMotion.DecideMove(animationsOn: true, userIsMovingAWindow: false, hadBrightBefore: true, crossesMonitors: false));
    }

    [Theory]
    [InlineData(false, false, true, false)]   // animation off
    [InlineData(true, true, true, false)]     // the user is dragging or sizing a window: the hole stays on its live frame
    [InlineData(true, false, false, false)]   // nothing was bright before, so there is nothing to glide from
    [InlineData(true, false, true, true)]     // the bright area lands on another monitor
    public void EverythingElseSnaps(bool animations, bool moving, bool hadBright, bool crosses)
    {
        Assert.Equal(FocusDimMotion.Move.Snap, FocusDimMotion.DecideMove(animations, moving, hadBright, crosses));
    }

    // ---- monitors

    [Fact]
    public void AHoleTouchesTheMonitorsItOverlaps()
    {
        Assert.Equal(0b010UL, FocusDimMotion.MonitorsTouched((100, 100, 800, 600), Monitors));
        Assert.Equal(0b100UL, FocusDimMotion.MonitorsTouched((3500, 10, 400, 300), Monitors));
        Assert.Equal(0b001UL, FocusDimMotion.MonitorsTouched((-2000, 50, 500, 500), Monitors));
    }

    [Fact]
    public void AHoleOnTheSeamTouchesBothSides()
    {
        // Straddling the left edge of the ultrawide: the 27 inch and the ultrawide.
        Assert.Equal(0b011UL, FocusDimMotion.MonitorsTouched((-300, 100, 800, 600), Monitors));
        // Exactly flush against the seam touches only its own side (no overlap with the neighbour).
        Assert.Equal(0b010UL, FocusDimMotion.MonitorsTouched((0, 100, 500, 500), Monitors));
        Assert.Equal(0b001UL, FocusDimMotion.MonitorsTouched((-500, 100, 500, 500), Monitors));
    }

    [Fact]
    public void EmptyAndOffScreenHolesTouchNothing()
    {
        Assert.Equal(0UL, FocusDimMotion.MonitorsTouched((100, 100, 0, 0), Monitors));
        Assert.Equal(0UL, FocusDimMotion.MonitorsTouched((9000, 9000, 100, 100), Monitors));
    }

    [Fact]
    public void MovingAcrossTheSeamIsACrossingButMovingWithinAMonitorIsNot()
    {
        var onUltrawide = new[] { (100.0, 100.0, 800.0, 600.0) };
        var onLeft = new[] { (-2000.0, 100.0, 800.0, 600.0) };
        var straddling = new[] { (-400.0, 100.0, 800.0, 600.0) };
        Assert.True(FocusDimMotion.CrossesMonitors(onUltrawide, onLeft, Monitors));
        Assert.True(FocusDimMotion.CrossesMonitors(onLeft, straddling, Monitors));       // it now reaches the ultrawide too
        Assert.False(FocusDimMotion.CrossesMonitors(onUltrawide, new[] { (900.0, 300.0, 800.0, 600.0) }, Monitors));
        Assert.False(FocusDimMotion.CrossesMonitors(straddling, straddling, Monitors));
    }

    [Fact]
    public void AnEmptySideIsNeverACrossing()
    {
        Assert.False(FocusDimMotion.CrossesMonitors(Array.Empty<(double, double, double, double)>(), new[] { (100.0, 100.0, 800.0, 600.0) }, Monitors));
        Assert.False(FocusDimMotion.CrossesMonitors(new[] { (100.0, 100.0, 800.0, 600.0) }, Array.Empty<(double, double, double, double)>(), Monitors));
    }

    // ---- which rectangles change (which pooled window carries which rectangle)

    private static List<(int, int, int, int)> Around((int L, int T, int R, int B) hole, int w = 3440, int h = 1440) =>
        FocusDimLook.Complement(new[] { hole }, w, h);

    [Fact]
    public void TheFirstRectanglesAllComeUp()
    {
        var slots = new RectSlots();
        var changes = slots.Update(Around((500, 300, 1500, 1000)));
        Assert.Equal(4, changes.Count);
        Assert.All(changes, c => { Assert.True(c.Visible); Assert.True(c.BecameVisible); });
        Assert.Equal(new[] { 0, 1, 2, 3 }, changes.Select(c => c.Slot).OrderBy(i => i));
        Assert.Equal(4, slots.Count);
    }

    [Fact]
    public void NothingChangesWhenTheHoleDoesNotMove()
    {
        var slots = new RectSlots();
        slots.Update(Around((500, 300, 1500, 1000)));
        Assert.Empty(slots.Update(Around((500, 300, 1500, 1000))));
    }

    [Fact]
    public void DraggingAWindowKeepsEachRectangleOnTheSameWindow()
    {
        var slots = new RectSlots();
        slots.Update(Around((500, 300, 1500, 1000)));
        var before = slots.Current.ToList();
        for (var step = 1; step <= 40; step++)
        {
            var changes = slots.Update(Around((500 + step * 7, 300 + step * 3, 1500 + step * 7, 1000 + step * 3)));
            Assert.All(changes, c => { Assert.True(c.Visible); Assert.False(c.BecameVisible); });
            Assert.Equal(4, slots.Count);                      // never a fifth window
            Assert.Equal(4, slots.Current.Count(r => r.HasValue));
        }
        // Each window still carries the same kind of rectangle (the one above, left, right, below), only bigger or smaller.
        var after = slots.Current.ToList();
        for (var i = 0; i < 4; i++)
        {
            Assert.True(before[i]!.Value.Top == 0 == (after[i]!.Value.Top == 0));
            Assert.True(before[i]!.Value.Left == 0 == (after[i]!.Value.Left == 0));
        }
    }

    [Fact]
    public void OnlyTheRectanglesThatMovedAreReported()
    {
        var slots = new RectSlots();
        slots.Update(Around((500, 300, 1500, 1000)));
        // The window moves down by 20: the rectangle above grows, the one below shrinks, the left and right ones keep their size but move (their top and bottom edges follow the window).
        var changes = slots.Update(Around((500, 320, 1500, 1020)));
        Assert.Equal(4, changes.Count);
        // The window moves sideways only: above and below do not change at all.
        slots.Update(Around((500, 320, 1500, 1020)));
        var sideways = slots.Update(Around((560, 320, 1560, 1020)));
        Assert.Equal(2, sideways.Count);
        Assert.All(sideways, c => Assert.True(c.Rect.Top == 320 && c.Rect.Bottom == 1020));
    }

    [Fact]
    public void TouchingAnEdgeHidesOneWindowAndLeavingBringsItBack()
    {
        var slots = new RectSlots();
        slots.Update(Around((500, 300, 1500, 1000)));
        var gone = slots.Update(Around((0, 300, 1000, 1000)));            // flush with the left edge: no rectangle on the left
        Assert.Contains(gone, c => !c.Visible);
        Assert.Equal(3, slots.Current.Count(r => r.HasValue));
        Assert.Equal(4, slots.Count);                                      // the window stays in the pool, hidden
        var back = slots.Update(Around((200, 300, 1200, 1000)));
        Assert.Contains(back, c => c.Visible && c.BecameVisible);
        Assert.Equal(4, slots.Current.Count(r => r.HasValue));
        Assert.Equal(4, slots.Count);                                      // reused, not made again
    }

    [Fact]
    public void ARectangleNeverSitsOnTwoWindowsAndTheyNeverOverlap()
    {
        var random = new Random(20261025);
        var slots = new RectSlots();
        for (var round = 0; round < 300; round++)
        {
            int l = random.Next(-200, 3300), t = random.Next(-100, 1300);
            var holes = new List<(int, int, int, int)> { (l, t, l + random.Next(100, 1500), t + random.Next(100, 900)) };
            if (random.Next(3) == 0) holes.Add((0, 1380, 3440, 1440));        // a taskbar
            var rects = FocusDimLook.Complement(holes, 3440, 1440);
            slots.Update(rects);
            var carried = slots.Current.Where(r => r.HasValue).Select(r => r!.Value).ToList();
            Assert.Equal(rects.OrderBy(r => r).ToList(), carried.OrderBy(r => r).ToList());   // exactly the wanted rectangles, once each
            Assert.Equal(carried.Count, carried.Distinct().Count());
        }
    }

    [Fact]
    public void TrimKeepsSparesBeyondTheLastVisibleWindow()
    {
        var slots = new RectSlots();
        slots.Update(Around((500, 300, 1500, 1000)));
        slots.Update(Array.Empty<(int, int, int, int)>());                // everything hidden
        Assert.Equal(4, slots.Count);
        Assert.Equal(2, slots.Trim(2));
        Assert.Equal(0, slots.Trim(0));
    }

    [Fact]
    public void TrimGrowsThePoolToTheSparesAndEveryOneIsHidden()
    {
        var slots = new RectSlots();
        slots.Update(Around((500, 300, 1500, 1000)));                      // 4 windows in use
        Assert.Equal(8, slots.Trim(4));                                    // 4 in use + 4 spares, though only 4 were ever needed
        Assert.Equal(4, slots.InUse);
        Assert.Equal(4, slots.Current.Count(r => r.HasValue));
        Assert.All(slots.Current.Skip(4), r => Assert.Null(r));            // the spares carry no rectangle: hidden
        Assert.Equal(8, slots.Trim(4));                                    // and trimming again changes nothing
    }

    [Fact]
    public void ARectangleCountThatGoesUpUsesASpareInsteadOfGrowingThePool()
    {
        var slots = new RectSlots();
        slots.Update(Around((0, 300, 1000, 1000)));                        // flush with the left edge: 3 rectangles
        Assert.Equal(7, slots.Trim(4));
        var changes = slots.Update(Around((200, 300, 1200, 1000)));        // away from the edge: 4 rectangles
        Assert.Equal(4, slots.Current.Count(r => r.HasValue));
        Assert.Equal(7, slots.Count);                                      // no window was added to the pool
        Assert.Contains(changes, c => c.Visible && c.BecameVisible);
        Assert.All(changes, c => Assert.True(c.Slot < 7));
    }

    [Fact]
    public void TrimNeverCountsSparesTwiceAndShrinksWhenMoreAreHidden()
    {
        var slots = new RectSlots();
        slots.Update(Around((500, 300, 1500, 1000)));
        slots.Trim(4);
        slots.Update(Array.Empty<(int, int, int, int)>());                 // everything hidden: only the spares are left in use
        Assert.Equal(0, slots.InUse);
        Assert.Equal(4, slots.Trim(4));
    }

    [Fact]
    public void ResetHidesEveryWindowButKeepsThePoolForTheNextFocusDim()
    {
        var slots = new RectSlots();
        slots.Update(Around((500, 300, 1500, 1000)));
        slots.Trim(4);
        slots.Reset();
        Assert.Equal(8, slots.Count);
        Assert.Equal(0, slots.InUse);
        Assert.All(slots.Current, r => Assert.Null(r));
        var again = slots.Update(Around((500, 300, 1500, 1000)));
        Assert.Equal(4, again.Count);
        Assert.All(again, c => Assert.True(c.BecameVisible));
        Assert.Equal(8, slots.Count);                                      // came up on windows that were already there
    }

    // ---- the update throttle

    [Fact]
    public void TheFirstRequestRunsAtOnce()
    {
        var throttle = new UpdateThrottle(0.008);
        Assert.Equal(ThrottleAction.RunNow, throttle.Request(100.0).Action);
    }

    [Fact]
    public void ARequestInsideTheIntervalWaitsForItsEnd()
    {
        var throttle = new UpdateThrottle(0.008);
        throttle.Request(100.0);
        var d = throttle.Request(100.003);
        Assert.Equal(ThrottleAction.Schedule, d.Action);
        Assert.Equal(0.005, d.DelaySeconds, 6);
        Assert.Equal(ThrottleAction.AlreadyScheduled, throttle.Request(100.004).Action);
        Assert.Equal(ThrottleAction.AlreadyScheduled, throttle.Request(100.0079).Action);
        throttle.Fired(100.008);
        Assert.False(throttle.IsScheduled);
    }

    [Fact]
    public void AThousandEventsASecondMakeAtMostOneBatchPerInterval()
    {
        var throttle = new UpdateThrottle(0.008);
        double now = 50, nextFire = double.PositiveInfinity;
        var batches = 0;
        // A 1000 Hz mouse for two seconds: an event every millisecond. Waiting updates run when their time comes, as the dispatcher timer does.
        for (var i = 0; i < 2000; i++)
        {
            now = 50 + i / 1000.0;
            if (now >= nextFire) { throttle.Fired(nextFire); nextFire = double.PositiveInfinity; batches++; }
            var d = throttle.Request(now);
            if (d.Action == ThrottleAction.RunNow) batches++;
            else if (d.Action == ThrottleAction.Schedule) nextFire = now + d.DelaySeconds;
        }
        Assert.InRange(batches, 200, 252);          // about one every 8 ms: never more than 2 seconds / 8 ms, and the moving window is never starved
    }

    [Fact]
    public void AfterTheQuietTheNextEventRunsAtOnceAgain()
    {
        var throttle = new UpdateThrottle(0.008);
        throttle.Request(10.0);
        Assert.Equal(ThrottleAction.RunNow, throttle.Request(10.5).Action);
    }

    [Fact]
    public void ResetForgetsAWaitingUpdate()
    {
        var throttle = new UpdateThrottle(0.008);
        throttle.Request(1.0);
        throttle.Request(1.001);
        throttle.Reset();
        Assert.False(throttle.IsScheduled);
        Assert.Equal(ThrottleAction.RunNow, throttle.Request(1.002).Action);
    }

    // ---- the log line

    [Fact]
    public void TheLineComesOnceASecondAndOnlyForRealMoves()
    {
        var stats = new BatchStats();
        Assert.Null(stats.Report(0));                                        // starts the first second
        for (var i = 0; i < 60; i++) { stats.Event(); stats.Event(); stats.Batch(2.0, 8); }
        Assert.Null(stats.Report(0.5));                                       // not a second yet
        var line = stats.Report(1.0);
        Assert.NotNull(line);
        Assert.Contains("60 batches/s", line);
        Assert.Contains("average 2.00 ms", line);
        Assert.Contains("8.0 windows moved per batch", line);
        Assert.Contains("120 window events/s", line);
        Assert.Null(stats.Report(1.2));                                       // counters started again
        stats.Batch(1.0, 3);                                                  // one batch is a focus change, not a drag
        Assert.Null(stats.Report(2.5));
        Assert.Null(stats.Report(4.0));                                       // and nothing is logged for a quiet second
    }

    [Fact]
    public void TheLineShowsTheLongestBatch()
    {
        var stats = new BatchStats();
        stats.Report(0);
        stats.Batch(1.0, 5); stats.Batch(9.5, 5); stats.Batch(1.5, 5);
        Assert.Contains("longest 9.50 ms", stats.Report(1.0));
    }

    // ---- the design, guarded in the source (the Win32 side cannot run in tests)

    [Fact]
    public void FocusDimDoesNotRepaintAWpfWindowPerFrameAndMovesEverythingInOneBatch()
    {
        var root = PageRebuildSourceTests.SourceRoot();
        if (root == null) return;                                           // run from somewhere the sources are not
        string Read(string name) => File.ReadAllText(Directory.EnumerateFiles(root, name, SearchOption.AllDirectories).First(f => !f.Contains($"{Path.DirectorySeparatorChar}obj{Path.DirectorySeparatorChar}")));
        var service = Read("DesktopService.cs");
        var layers = Read("DimLayers.cs");
        Assert.DoesNotContain("CombinedGeometry", service + layers);        // the per-frame software repaint that made dragging choppy
        Assert.DoesNotContain("AllowsTransparency = true", service + layers);
        Assert.Contains("BeginDeferWindowPos", layers);
        Assert.Contains("EndDeferWindowPos", layers);
        Assert.Contains("WinEventHooks", service);                          // the window is followed by events, not only by the timer
        Assert.Contains("DecideMove", service);                             // and a drag never glides
    }
}
