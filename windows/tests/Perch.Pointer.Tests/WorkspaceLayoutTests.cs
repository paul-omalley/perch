using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

/// <summary>Workspaces: where a window goes, which running window is whose, what a run will do, and how its result reads.</summary>
public class WorkspaceLayoutTests
{
    // A 1920x1080 main display with a 40 px taskbar, and a 4K display to its right drawn at 150% (physical pixels throughout).
    private static readonly WorkDisplay Main = new(0, "DELL U2415", new RectD(0, 0, 1920, 1040), new RectD(0, 0, 1920, 1080), IsMain: true, Scale: 1);
    private static readonly WorkDisplay Side = new(1, "LG HDR 4K", new RectD(1920, 0, 3840, 2080), new RectD(1920, 0, 3840, 2160), Scale: 1.5);
    private static readonly IReadOnlyList<WorkDisplay> Two = new[] { Main, Side };

    private static WorkspaceItem Item(string name, string exe, FrameFraction? frame = null, DisplayRef? display = null, bool launch = true, string? title = null) => new()
    {
        AppName = name, Windows = new WindowsTarget { Exe = exe }, Frame = frame ?? new FrameFraction(0, 0, 0.5, 1), Display = display, LaunchIfClosed = launch, TitleContains = title,
    };

    // ---- choosing a display

    [Fact]
    public void ADisplayIsMatchedByNameFirst()
    {
        // The name says the 4K display even though the index says the first one.
        Assert.Same(Side, WorkspaceLayout.ChooseDisplay(new DisplayRef(0, "lg hdr 4k"), Two));
    }

    [Fact]
    public void WithoutAMatchingNameTheIndexIsUsed() => Assert.Same(Side, WorkspaceLayout.ChooseDisplay(new DisplayRef(1, "Studio Display"), Two));

    [Fact]
    public void WithNeitherTheMainDisplayIsUsed()
    {
        Assert.Same(Main, WorkspaceLayout.ChooseDisplay(new DisplayRef(5, "Gone"), Two));
        Assert.Same(Main, WorkspaceLayout.ChooseDisplay(null, Two));
        var solo = new[] { Side };
        Assert.Same(Side, WorkspaceLayout.ChooseDisplay(new DisplayRef(0, "x"), solo));                // the only display, even when it is not marked main
        Assert.Null(WorkspaceLayout.ChooseDisplay(new DisplayRef(0, "x"), Array.Empty<WorkDisplay>()));
    }

    [Fact]
    public void TwoDisplaysWithTheSameNameAreToldApartByIndex()
    {
        var a = new WorkDisplay(0, "DELL U2415", new RectD(0, 0, 1920, 1080), new RectD(0, 0, 1920, 1080), IsMain: true);
        var b = new WorkDisplay(1, "DELL U2415", new RectD(1920, 0, 1920, 1080), new RectD(1920, 0, 1920, 1080));
        Assert.Same(b, WorkspaceLayout.ChooseDisplay(new DisplayRef(1, "DELL U2415"), new[] { a, b }));
        Assert.Same(a, WorkspaceLayout.ChooseDisplay(new DisplayRef(0, "DELL U2415"), new[] { a, b }));
    }

    // ---- fractions to pixels

    [Fact]
    public void ALeftHalfFillsTheLeftHalfOfTheUsableArea()
    {
        var p = WorkspaceLayout.Resolve(Item("A", @"C:\a.exe", new FrameFraction(0, 0, 0.5, 1), new DisplayRef(0, "DELL U2415")), Two)!;
        Assert.Same(Main, p.Display);
        Assert.Equal(new RectD(0, 0, 960, 1040), p.Frame);
    }

    [Fact]
    public void ADisplayAtAHigherScaleAndAnOffsetIsInPhysicalPixels()
    {
        var p = WorkspaceLayout.Resolve(Item("A", @"C:\a.exe", new FrameFraction(0.5, 0.25, 0.5, 0.75), new DisplayRef(1, "LG HDR 4K")), Two)!;
        Assert.Equal(new RectD(1920 + 1920, 520, 1920, 1560), p.Frame);
        Assert.Equal(1.5, p.Display.Scale);
    }

    [Fact]
    public void FractionsThatHangOverAnEdgeAreMovedBackInside()
    {
        var p = WorkspaceLayout.Resolve(Item("A", @"C:\a.exe", new FrameFraction(0.8, 0.9, 0.5, 0.5), new DisplayRef(0, "DELL U2415")), Two)!;
        Assert.Equal(960, p.Frame.Width);
        Assert.Equal(520, p.Frame.Height);
        Assert.Equal(960, p.Frame.X);                       // pushed back so its right edge is the display's
        Assert.Equal(520, p.Frame.Y);
        Assert.True(p.Frame.MaxX <= Main.Work.MaxX && p.Frame.MaxY <= Main.Work.MaxY);
    }

    [Fact]
    public void ABrokenFrameNeverMakesAnInvisibleWindow()
    {
        var f = WorkspaceLayout.Clamp(new FrameFraction(-3, double.NaN, 0, -1));
        Assert.Equal(0, f.X);
        Assert.Equal(0, f.Y);
        Assert.Equal(WorkspaceLayout.MinFraction, f.W);
        Assert.Equal(WorkspaceLayout.MinFraction, f.H);
        var big = WorkspaceLayout.Clamp(new FrameFraction(0.2, 0.2, 7, 7));
        Assert.Equal(new FrameFraction(0, 0, 1, 1), big);
    }

    [Fact]
    public void NeighbouringWindowsMeetWithNoGapAndNoOverlap()
    {
        var work = new RectD(0, 0, 1366, 728);              // an odd width, so thirds do not divide into whole pixels
        var parts = new[] { new FrameFraction(0, 0, 1.0 / 3, 1), new FrameFraction(1.0 / 3, 0, 1.0 / 3, 1), new FrameFraction(2.0 / 3, 0, 1.0 / 3, 1) };
        var rects = parts.Select(f => WorkspaceLayout.ToPixels(f, work)).ToList();
        Assert.Equal(0, rects[0].X);
        Assert.Equal(rects[0].MaxX, rects[1].X);
        Assert.Equal(rects[1].MaxX, rects[2].X);
        Assert.Equal(1366, rects[2].MaxX);
    }

    [Fact]
    public void NoDisplaysMeansNoPlace() => Assert.Null(WorkspaceLayout.Resolve(Item("A", @"C:\a.exe"), Array.Empty<WorkDisplay>()));

    [Fact]
    public void ADisplayThatIsGoneFallsBackToTheMainOne()
    {
        var p = WorkspaceLayout.Resolve(Item("A", @"C:\a.exe", new FrameFraction(0.5, 0, 0.5, 1), new DisplayRef(4, "Projector")), new[] { Main })!;
        Assert.Same(Main, p.Display);
        Assert.Equal(new RectD(960, 0, 960, 1040), p.Frame);
    }

    // ---- capture: from a frame back to fractions

    [Fact]
    public void AWindowIsOnTheDisplayItMostlyCovers()
    {
        Assert.Same(Side, WorkspaceLayout.DisplayFor(new RectD(1800, 100, 1000, 600), Two));         // 120 px on the first, 880 on the second
        Assert.Same(Main, WorkspaceLayout.DisplayFor(new RectD(100, 100, 500, 500), Two));
    }

    [Fact]
    public void AWindowOffEveryDisplayIsOnTheNearestOne()
    {
        Assert.Same(Side, WorkspaceLayout.DisplayFor(new RectD(6000, 100, 300, 300), Two));
        Assert.Same(Main, WorkspaceLayout.DisplayFor(new RectD(-900, 100, 300, 300), Two));
        Assert.Null(WorkspaceLayout.DisplayFor(new RectD(0, 0, 10, 10), Array.Empty<WorkDisplay>()));
    }

    [Fact]
    public void CapturingThenResolvingGivesBackTheSamePlace()
    {
        var frame = new RectD(1920 + 384, 208, 1536, 1040);
        var f = WorkspaceLayout.FractionOf(frame, Side);
        Assert.Equal(0.1, f.X);
        Assert.Equal(0.1, f.Y);
        Assert.Equal(0.4, f.W);
        Assert.Equal(0.5, f.H);
        Assert.Equal(frame, WorkspaceLayout.ToPixels(f, Side.Work));
    }

    [Fact]
    public void ACapturedFractionIsHeldInsideTheDisplay()
    {
        var f = WorkspaceLayout.FractionOf(new RectD(-50, -50, 2100, 1200), Main);
        Assert.Equal(new FrameFraction(0, 0, 1, 1), f);
    }

    [Fact]
    public void TheSameWorkspaceFitsADifferentResolution()
    {
        var item = Item("A", @"C:\a.exe", new FrameFraction(0.5, 0, 0.5, 1), new DisplayRef(0, "Laptop"));
        var laptop = new WorkDisplay(0, "Laptop", new RectD(0, 0, 1366, 728), new RectD(0, 0, 1366, 768), IsMain: true);
        Assert.Equal(new RectD(683, 0, 683, 728), WorkspaceLayout.Resolve(item, new[] { laptop })!.Frame);
        Assert.Equal(new RectD(960, 0, 960, 1040), WorkspaceLayout.Resolve(item, new[] { Main })!.Frame);
    }

    // ---- words

    [Theory]
    [InlineData(0, 0, 1, 1, "full screen")]
    [InlineData(0, 0, 0.5, 1, "left half")]
    [InlineData(0.5, 0, 0.5, 1, "right half")]
    [InlineData(0, 0, 1, 0.5, "top half")]
    [InlineData(0, 0.5, 1, 0.5, "bottom half")]
    [InlineData(0.5, 0.5, 0.5, 0.5, "bottom right quarter")]
    [InlineData(0, 0, 0.5, 0.5, "top left quarter")]
    [InlineData(0.3333, 0, 0.3333, 1, "middle third")]
    [InlineData(0.6667, 0, 0.3333, 1, "right third")]
    [InlineData(0, 0, 0.6667, 1, "left two thirds")]
    [InlineData(0.1, 0.2, 0.4, 0.5, "40% by 50% at 10%, 20%")]
    public void AFrameInWords(double x, double y, double w, double h, string expected) =>
        Assert.Equal(expected, WorkspaceLayout.FrameWords(new FrameFraction(x, y, w, h)));

    [Fact]
    public void ALineAndASummary()
    {
        var w = new Workspace { Items = { Item("Edge", @"C:\e.exe", new FrameFraction(0, 0, 0.5, 1), new DisplayRef(0, "DELL U2415")), Item("Code", @"C:\c.exe", new FrameFraction(0.5, 0, 0.5, 1), new DisplayRef(1, "LG HDR 4K")) } };
        Assert.Equal("Edge: left half of DELL U2415", WorkspaceLayout.ItemLine(w.Items[0]));
        Assert.Equal("2 apps on 2 displays", WorkspaceLayout.Summary(w));
        Assert.Equal("No apps yet", WorkspaceLayout.Summary(new Workspace()));
        Assert.Equal("1 app on 1 display", WorkspaceLayout.Summary(new Workspace { Items = { w.Items[0] } }));
        Assert.Equal("Edge: full screen of the main display", WorkspaceLayout.ItemLine(Item("Edge", @"C:\e.exe", new FrameFraction(0, 0, 1, 1))));
    }

    // ---- which running window is whose

    private static WindowFacts W(long h, string title, string exe) => new(h, title, "Cls", exe, (int)h);

    [Fact]
    public void AWindowMatchesByTheFullPathOrTheFileName()
    {
        var item = Item("Edge", @"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe");
        Assert.True(WorkspaceMatch.Matches(item, W(1, "x", @"c:\program files (x86)\microsoft\edge\application\MSEDGE.EXE")));
        Assert.True(WorkspaceMatch.Matches(item, W(1, "x", @"C:\Program Files\Microsoft\Edge\Application\msedge.exe")));      // installed somewhere else here
        Assert.False(WorkspaceMatch.Matches(item, W(1, "x", @"C:\Program Files\Google\Chrome\chrome.exe")));
        Assert.False(WorkspaceMatch.Matches(item, new WindowFacts(1, "x", "Cls", null, 1)));
        Assert.False(WorkspaceMatch.Matches(new WorkspaceItem { AppName = "Mac only" }, W(1, "x", @"C:\a.exe")));
    }

    [Fact]
    public void ATitleFilterNarrowsTheMatch()
    {
        var item = Item("Chrome", @"C:\chrome.exe", title: "gmail");
        Assert.True(WorkspaceMatch.Matches(item, W(1, "Inbox - Gmail - Chrome", @"C:\chrome.exe")));
        Assert.False(WorkspaceMatch.Matches(item, W(1, "Calendar - Chrome", @"C:\chrome.exe")));
    }

    [Fact]
    public void TwoItemsForOneProgramGetTwoWindows()
    {
        var items = new[] { Item("Chrome", @"C:\chrome.exe"), Item("Chrome 2", @"C:\chrome.exe") };
        var windows = new[] { W(10, "One", @"C:\chrome.exe"), W(11, "Two", @"C:\chrome.exe") };
        var got = WorkspaceMatch.Assign(items, windows);
        Assert.Equal(10, got[0]!.Handle);
        Assert.Equal(11, got[1]!.Handle);
        Assert.Null(WorkspaceMatch.Assign(items, new[] { windows[0] })[1]);
    }

    [Fact]
    public void AnItemWithATitleFilterChoosesBeforeAGeneralOne()
    {
        var items = new[] { Item("Any Chrome", @"C:\chrome.exe"), Item("Gmail", @"C:\chrome.exe", title: "Gmail") };
        var windows = new[] { W(10, "Inbox - Gmail", @"C:\chrome.exe"), W(11, "News", @"C:\chrome.exe") };
        var got = WorkspaceMatch.Assign(items, windows);
        Assert.Equal(11, got[0]!.Handle);                    // the general item took the other window
        Assert.Equal(10, got[1]!.Handle);
    }

    [Fact]
    public void WindowsAlreadyClaimedAreLeftAlone()
    {
        var got = WorkspaceMatch.Assign(new[] { Item("A", @"C:\a.exe") }, new[] { W(1, "x", @"C:\a.exe"), W(2, "y", @"C:\a.exe") }, new HashSet<long> { 1 });
        Assert.Equal(2, got[0]!.Handle);
    }

    // ---- the plan

    private static Workspace Plan3() => new()
    {
        Name = "Demo",
        Items =
        {
            Item("Edge", @"C:\edge.exe", new FrameFraction(0, 0, 0.5, 1)),                                // open: move
            Item("Code", @"C:\code.exe", new FrameFraction(0.5, 0, 0.5, 1)),                              // closed, launches
            Item("Slack", @"C:\slack.exe", launch: false),                                                // closed, may not launch
            new WorkspaceItem { AppName = "Foo", Mac = new MacTarget { BundleID = "com.foo" } },            // Mac only
            Item("Gone", @"C:\gone.exe"),                                                                 // closed, program not here
        },
    };

    [Fact]
    public void ThePlanSaysWhichToMoveLaunchAndSkipAndWhy()
    {
        var steps = WorkspacePlan.Build(Plan3(), new[] { W(5, "Docs", @"C:\edge.exe") }, Two, exists: p => !p.EndsWith("gone.exe"));
        Assert.Equal(new[] { StepKind.Move, StepKind.Launch, StepKind.Skip, StepKind.Skip, StepKind.Skip }, steps.Select(s => s.Kind));
        Assert.Equal(5, steps[0].Window!.Handle);
        Assert.NotNull(steps[0].Placement);
        Assert.Null(steps[1].Window);
        Assert.Equal("Slack is not open", steps[2].Reason);
        Assert.Equal("Foo has no Windows app", steps[3].Reason);
        Assert.Equal("Gone is not installed here", steps[4].Reason);
        Assert.Equal("Will launch 1, move 1, skip 3", WorkspacePlan.Preview(steps));
    }

    [Fact]
    public void WithoutAnExistsCheckAClosedAppIsAlwaysLaunched()
    {
        var steps = WorkspacePlan.Build(Plan3(), Array.Empty<WindowFacts>(), Two);
        Assert.Equal(StepKind.Launch, steps[4].Kind);
    }

    [Fact]
    public void AnItemWithNoPlaceSavedIsOnlyStarted()
    {
        var noPlace = new WorkspaceItem { AppName = "Free", Windows = new WindowsTarget { Exe = @"C:\free.exe" } };
        var w = new Workspace { Items = { noPlace } };
        var closed = WorkspacePlan.Build(w, Array.Empty<WindowFacts>(), Two);
        Assert.Equal(StepKind.Launch, closed[0].Kind);
        Assert.Null(closed[0].Placement);
        var open = WorkspacePlan.Build(w, new[] { W(3, "x", @"C:\free.exe") }, Two);
        Assert.Equal(StepKind.Skip, open[0].Kind);
        Assert.Equal("Free has no place saved", open[0].Reason);
        Assert.Null(WorkspaceLayout.Resolve(noPlace, Two));
        Assert.Equal("Free: opened, not placed", WorkspaceLayout.ItemLine(noPlace));
    }

    [Fact]
    public void NoDisplaysSkipsEverythingWithOneReason()
    {
        var steps = WorkspacePlan.Build(Plan3(), Array.Empty<WindowFacts>(), Array.Empty<WorkDisplay>());
        Assert.All(steps.Where(s => s.Item.Windows != null), s => Assert.Equal(StepKind.Skip, s.Kind));
        Assert.Equal("Will skip 5", WorkspacePlan.Preview(steps));
    }

    [Fact]
    public void AnEmptyWorkspaceHasNothingToDo()
    {
        Assert.Empty(WorkspacePlan.Build(new Workspace(), Array.Empty<WindowFacts>(), Two));
        Assert.Equal("Nothing to do", WorkspacePlan.Preview(Array.Empty<WorkspaceStep>()));
    }

    // ---- the result

    [Fact]
    public void TheSummaryReadsLikeTheContractsExample()
    {
        var r = new WorkspaceResult();
        for (var i = 0; i < 3; i++) r.Add(new StepResult("L" + i, StepOutcome.Launched));
        for (var i = 0; i < 2; i++) r.Add(new StepResult("M" + i, StepOutcome.Moved));
        r.Add(new StepResult("Foo", StepOutcome.Skipped, "Foo has no Windows app"));
        Assert.Equal("Launched 3, moved 2, skipped 1: Foo has no Windows app", r.Summary());
        Assert.Equal((3, 2, 1), (r.Launched, r.Moved, r.Skipped));
    }

    [Fact]
    public void TheSummaryLeavesOutWhatDidNotHappen()
    {
        var r = new WorkspaceResult();
        r.Add(new StepResult("A", StepOutcome.Moved));
        Assert.Equal("Moved 1", r.Summary());
        var s = new WorkspaceResult();
        s.Add(new StepResult("A", StepOutcome.Skipped, "A is not open"));
        Assert.Equal("Skipped 1: A is not open", s.Summary());
        Assert.Equal("That workspace has no apps.", new WorkspaceResult().Summary());
    }

    [Fact]
    public void ManySkipReasonsAreCut()
    {
        var r = new WorkspaceResult();
        for (var i = 1; i <= 5; i++) r.Add(new StepResult("A" + i, StepOutcome.Skipped, $"A{i} is not open"));
        Assert.Equal("Skipped 5: A1 is not open; A2 is not open; A3 is not open; and 2 more", r.Summary());
    }
}
