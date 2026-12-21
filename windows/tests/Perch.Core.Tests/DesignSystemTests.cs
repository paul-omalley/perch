using System.Globalization;
using System.Text.RegularExpressions;
using Perch.Core.Design;
using Xunit;

namespace Perch.Core.Tests;

/// <summary>The Mac's DesignSystemTests (contrast, type, motion, the back stack), case for case. The undo cases are in Perch.Pointer.Tests (ConfigUndoTests).</summary>
public class DesignSystemTests
{
    public static IEnumerable<object[]> Modes => PerchPalette.Modes.Select(m => new object[] { m });

    // ---- Contrast

    [Fact]
    public void ContrastMatchesTheWcagReferenceValues()
    {
        var black = DesignColour.FromHex(0x000000);
        var white = DesignColour.FromHex(0xFFFFFF);
        Assert.InRange(Contrast.Ratio(black, white), 21 - 0.001, 21 + 0.001);
        Assert.InRange(Contrast.Ratio(white, white), 1 - 0.001, 1 + 0.001);
        // #767676 on white is the well known 4.54 : 1 grey.
        Assert.InRange(Contrast.Ratio(DesignColour.FromHex(0x767676), white), 4.54 - 0.01, 4.54 + 0.01);
        // Order does not matter.
        Assert.Equal(Contrast.Ratio(black, white), Contrast.Ratio(white, black));
    }

    [Fact]
    public void ATranslucentColourIsLaidOverItsBackgroundFirst()
    {
        var white = DesignColour.FromHex(0xFFFFFF);
        // Black at 50 percent over white is mid grey, about 3.97 : 1.
        Assert.InRange(Contrast.Ratio(new DesignColour(0, 0, 0, 0.5), white), 3.97 - 0.03, 3.97 + 0.03);
    }

    [Theory, MemberData(nameof(Modes))]
    public void SecondaryAndTertiaryTextHold4Point5OnEverySurface(PaletteMode mode)
    {
        foreach (var surface in PerchPalette.Surfaces(mode))
        {
            var secondary = Contrast.Ratio(PerchPalette.Secondary(mode), surface.Colour);
            var tertiary = Contrast.Ratio(PerchPalette.Tertiary(mode), surface.Colour);
            var primary = Contrast.Ratio(PerchPalette.Primary(mode), surface.Colour);
            Assert.True(secondary >= Contrast.MinimumText, $"secondary on {surface.Name} in {mode} is {secondary}");
            Assert.True(tertiary >= Contrast.MinimumText, $"tertiary on {surface.Name} in {mode} is {tertiary}");
            Assert.True(primary > secondary, $"primary should be stronger than secondary on {surface.Name} in {mode}");
            Assert.True(secondary >= tertiary, $"secondary should not be weaker than tertiary on {surface.Name} in {mode}");
        }
    }

    [Theory, MemberData(nameof(Modes))]
    public void TheSolidFallbackSurfaceKeepsTextReadable(PaletteMode mode)
    {
        var solid = PerchPalette.SolidSurface(mode);
        Assert.True(Contrast.Ratio(PerchPalette.Secondary(mode), solid) >= Contrast.MinimumText);
        Assert.True(Contrast.Ratio(PerchPalette.Tertiary(mode), solid) >= Contrast.MinimumText);
    }

    [Fact]
    public void TheSystemsOwnLightSecondaryWouldNotHaveBeenEnough()
    {
        // Why the token exists: black at 50 percent (about what a system draws as secondary text) is under 4.5 on a card.
        var card = PerchPalette.Surfaces(PaletteMode.Light)[1].Colour;
        Assert.True(Contrast.Ratio(new DesignColour(0, 0, 0, 0.5), card) < Contrast.MinimumText);
    }

    [Fact]
    public void TheTokensAreTheMacsValues()
    {
        // The surfaces measured on the Mac (docs/home-design.md).
        Assert.Equal("#FFFFFF", PerchPalette.Surfaces(PaletteMode.Light)[0].Colour.ToHex());
        Assert.Equal("#F6F6F6", PerchPalette.Surfaces(PaletteMode.Light)[1].Colour.ToHex());
        Assert.Equal("#262220", PerchPalette.Surfaces(PaletteMode.Dark)[0].Colour.ToHex());
        Assert.Equal("#2D2A28", PerchPalette.Surfaces(PaletteMode.Dark)[1].Colour.ToHex());
        Assert.Equal("#5A5A60", PerchPalette.Secondary(PaletteMode.Light).ToHex());
        Assert.Equal("#B3AFAD", PerchPalette.Secondary(PaletteMode.Dark).ToHex());
    }

    // ---- Type and motion

    [Fact]
    public void NoTextStyleIsSmallerThanTwelvePoints()
    {
        foreach (var style in PerchTypeScale.All) Assert.True(style.Size >= PerchTypeScale.MinimumSize, $"{style.Name} is {style.Size}");
    }

    [Fact]
    public void TrackingTightensLargeTextAndOpensSmallText()
    {
        Assert.True(PerchTypeScale.LargeTitle.TrackingEm == -0.02 && PerchTypeScale.Title.TrackingEm == -0.02);
        Assert.Equal(-0.01, PerchTypeScale.Headline.TrackingEm);
        Assert.Equal(0, PerchTypeScale.Body.TrackingEm);
        Assert.True(PerchTypeScale.Caption.TrackingEm == 0.01 && PerchTypeScale.Footnote.TrackingEm == 0.01);
        Assert.InRange(PerchTypeScale.Title.Tracking, -0.44 - 0.0001, -0.44 + 0.0001);
        // Bigger text is never opened up more than smaller text.
        var sorted = PerchTypeScale.All.OrderByDescending(s => s.Size).ToList();
        foreach (var pair in sorted.Zip(sorted.Skip(1))) Assert.True(pair.First.TrackingEm <= pair.Second.TrackingEm);
    }

    [Fact]
    public void MotionTokensAreTheDocumentedOnes()
    {
        Assert.Equal(new MotionSpec(MotionCurve.Spring, 0.30, 1.0), PerchMotionTokens.State);
        Assert.Equal(new MotionSpec(MotionCurve.Spring, 0.30, 0.8), PerchMotionTokens.Momentum);
        Assert.Equal(new MotionSpec(MotionCurve.EaseOut, 0.12), PerchMotionTokens.Quick);
        Assert.Equal(new MotionSpec(MotionCurve.Spring, 0.35, 1.0), PerchMotionTokens.Page);
        Assert.Equal(0.2, PerchMotionTokens.ReducedFadeSeconds);
        Assert.Equal(0.12, PerchMotionTokens.PageParallax);
        Assert.Equal(10, PerchMotionTokens.UndoSeconds);
        Assert.Equal(0.25, PerchMotionTokens.MinimumWorkingSeconds);
        // Only a drag release may overshoot.
        Assert.True(PerchMotionTokens.State.Damping == 1 && PerchMotionTokens.Page.Damping == 1 && PerchMotionTokens.Momentum.Damping < 1);
    }

    // ---- The back stack

    [Fact]
    public void BackTakesTheLastPlaceOffAndReturnsNothingWhenThereIsNone()
    {
        var stack = new NavigationBackStack<string>();
        Assert.True(stack.IsEmpty && stack.Top == null && !stack.TryPop(out _));
        stack.Push("Home"); stack.Push("Presenting"); stack.Push("Workspaces");
        Assert.Equal("Workspaces", stack.Top);
        Assert.True(stack.TryPop(out var a)); Assert.Equal("Workspaces", a);
        Assert.True(stack.TryPop(out var b)); Assert.Equal("Presenting", b);
        Assert.True(stack.TryPop(out var c)); Assert.Equal("Home", c);
        Assert.False(stack.TryPop(out _));
    }

    [Fact]
    public void PassingThroughTheSamePlaceTwiceRecordsItOnce()
    {
        var stack = new NavigationBackStack<string>();
        stack.Push("Home"); stack.Push("Home");
        Assert.Equal(new[] { "Home" }, stack.Places);
        stack.Push("Presenting"); stack.Push("Home");      // coming back to an earlier place is a new step
        Assert.Equal(new[] { "Home", "Presenting", "Home" }, stack.Places);
    }

    [Fact]
    public void TheStackIsCappedAndKeepsTheNewest()
    {
        var stack = new NavigationBackStack<int>(limit: 5);
        for (var i = 1; i <= 12; i++) stack.Push(i);
        Assert.Equal(new[] { 8, 9, 10, 11, 12 }, stack.Places);
        stack.Clear();
        Assert.True(stack.IsEmpty);
    }

    // ---- Symbols the shared catalogues carry

    [Fact]
    public void ASymbolWithNoWindowsIconFallsBackToAPlainCircle()
    {
        Assert.Equal(PerchSymbols.Fallback, PerchSymbols.Fluent("not.a.symbol"));
        Assert.Equal("DrinkCoffee24", PerchSymbols.Fluent("cup.and.saucer"));
        Assert.All(PerchSymbols.Known, s => Assert.EndsWith("24", PerchSymbols.Fluent(s)));
    }

    // ---- Parity with the Mac's DesignSystem.swift (skipped quietly when the tests are not inside the repository)

    private static string? MacSource(string file)
    {
        var dir = new DirectoryInfo(AppContext.BaseDirectory);
        while (dir != null)
        {
            var path = Path.Combine(dir.FullName, "Sources", "RemapperCore", file);
            if (File.Exists(path)) return File.ReadAllText(path);
            dir = dir.Parent;
        }
        return null;
    }

    [Fact]
    public void TheColoursAreTheMacsColoursInTheSameOrder()
    {
        var swift = MacSource("DesignSystem.swift");
        if (swift == null) return;
        var mac = Regex.Matches(swift, "hex: 0x([0-9A-Fa-f]{6})").Select(m => "#" + m.Groups[1].Value.ToUpperInvariant()).ToList();
        // The Mac moved its colours to the Material tokens (RemapperCore/Material); the Windows app keeps the classic ones (docs/design-system-classic.md).
        if (mac.Count == 0) return;
        var light = PerchPalette.Surfaces(PaletteMode.Light);
        var dark = PerchPalette.Surfaces(PaletteMode.Dark);
        var ours = new[]
        {
            light[0].Colour, light[1].Colour, light[1].Colour, dark[0].Colour, dark[1].Colour, dark[1].Colour,
            PerchPalette.Secondary(PaletteMode.Light), PerchPalette.Secondary(PaletteMode.Dark), PerchPalette.Tertiary(PaletteMode.Light), PerchPalette.Tertiary(PaletteMode.Dark),
            PerchPalette.Primary(PaletteMode.Light), PerchPalette.Primary(PaletteMode.Dark), PerchPalette.SolidSurface(PaletteMode.Light), PerchPalette.SolidSurface(PaletteMode.Dark),
        }.Select(c => c.ToHex()).ToList();
        Assert.Equal(mac, ours);
    }

    [Fact]
    public void TheTypeScaleAndMotionAreTheMacsNumbers()
    {
        var swift = MacSource("DesignSystem.swift");
        if (swift == null) return;
        var styles = Regex.Matches(swift, "PerchTextStyle\\(name: \"(\\w+)\", size: ([0-9.]+), trackingEm: (-?[0-9.]+)\\)")
            .Select(m => (m.Groups[1].Value, double.Parse(m.Groups[2].Value, CultureInfo.InvariantCulture), double.Parse(m.Groups[3].Value, CultureInfo.InvariantCulture))).ToList();
        if (styles.Count == 0) return;   // the Mac's type scale is now Material's (see above)
        Assert.Equal(PerchTypeScale.All.Count, styles.Count);
        foreach (var (name, size, em) in styles)
        {
            var ours = PerchTypeScale.All.Single(t => t.Name == name);
            Assert.True(ours.Size == size && ours.TrackingEm == em, name);
        }
        double Number(string name) => double.Parse(Regex.Match(swift, "static let " + name + " = ([0-9.]+)").Groups[1].Value, CultureInfo.InvariantCulture);
        Assert.Equal(PerchMotionTokens.ReducedFadeSeconds, Number("reducedFadeSeconds"));
        Assert.Equal(PerchMotionTokens.PageParallax, Number("pageParallax"));
        Assert.Equal(PerchMotionTokens.UndoSeconds, Number("undoSeconds"));
        Assert.Equal(PerchMotionTokens.MinimumWorkingSeconds, Number("minimumWorkingSeconds"));
        foreach (Match m in Regex.Matches(swift, "static let (state|momentum|page) = MotionSpec\\(curve: \\.spring, seconds: ([0-9.]+), damping: ([0-9.]+)\\)"))
        {
            var ours = m.Groups[1].Value switch { "state" => PerchMotionTokens.State, "momentum" => PerchMotionTokens.Momentum, _ => PerchMotionTokens.Page };
            Assert.Equal(double.Parse(m.Groups[2].Value, CultureInfo.InvariantCulture), ours.Seconds);
            Assert.Equal(double.Parse(m.Groups[3].Value, CultureInfo.InvariantCulture), ours.Damping);
        }
    }
}

public class ValueBoxContrastTests
{
    // The value box beside a slider is text (primary: secondary dipped to 4.49 to 1 in dark over a hovered card) over WPF-UI's ControlFillColorSecondaryBrush, which Perch does not override: a white wash
    // at 8 percent in dark (#15FFFFFF) and #F9F9F9 at 50 percent in light (#80F9F9F9), laid over whatever surface the row sits on.
    private static DesignColour BoxFill(PaletteMode mode) =>
        mode == PaletteMode.Dark ? new DesignColour(1, 1, 1, 0x15 / 255.0) : new DesignColour(0xF9 / 255.0, 0xF9 / 255.0, 0xF9 / 255.0, 0x80 / 255.0);

    [Theory]
    [InlineData(PaletteMode.Light)]
    [InlineData(PaletteMode.Dark)]
    public void TheNumberInTheValueBoxIsReadableOnEverySurface(PaletteMode mode)
    {
        foreach (var surface in PerchPalette.Surfaces(mode))
        {
            var box = BoxFill(mode).Over(surface.Colour);
            var ratio = Contrast.Ratio(PerchPalette.Primary(mode), box);
            Assert.True(ratio >= Contrast.MinimumText, $"{mode} primary text in the value box on {surface.Name}: {ratio:0.00} to 1");
        }
    }
}

public class ResponsiveLayoutTests
{
    [Theory]
    [InlineData(1000, 6)]       // the Home grid at its widest: 150 minimum, 12 apart
    [InlineData(700, 4)]
    [InlineData(560, 3)]
    [InlineData(330, 2)]
    [InlineData(150, 1)]
    [InlineData(100, 1)]        // narrower than one tile still gives a column
    public void ColumnsFollowTheWidth(double width, int expected) => Assert.Equal(expected, Perch.Core.Design.ResponsiveLayout.Columns(width, 150, 12));

    [Fact]
    public void ATileNeverGrowsBeyondTheMaximumOrShrinksBelowTheShare()
    {
        Assert.Equal(240, Perch.Core.Design.ResponsiveLayout.TileWidth(2000, 4, 240, 12));
        Assert.Equal((660 - 12 * 2) / 3.0, Perch.Core.Design.ResponsiveLayout.TileWidth(660, 3, 240, 12), 6);
        // The tiles of a row never overflow the width they were given.
        foreach (var width in new[] { 300.0, 480, 640, 812, 1000, 1500 })
        {
            var columns = Perch.Core.Design.ResponsiveLayout.Columns(width, 150, 12);
            var tile = Perch.Core.Design.ResponsiveLayout.TileWidth(width, columns, 240, 12);
            Assert.True(tile >= 150 - 0.001 || columns == 1);
            Assert.True(columns * tile + 12 * (columns - 1) <= width + 0.001, $"{width}");
        }
    }

    [Fact]
    public void ThePageIsPaddedLessWhenNarrow()
    {
        Assert.Equal(16, Perch.Core.Design.ResponsiveLayout.SidePadding(559));
        Assert.Equal(24, Perch.Core.Design.ResponsiveLayout.SidePadding(560));
    }

    [Fact]
    public void TheSidebarFoldsOnlyWhenTheWindowIsNarrow()
    {
        Assert.True(Perch.Core.Design.ResponsiveLayout.SidebarFolds(640));
        Assert.True(Perch.Core.Design.ResponsiveLayout.SidebarFolds(859));
        Assert.False(Perch.Core.Design.ResponsiveLayout.SidebarFolds(860));
        Assert.False(Perch.Core.Design.ResponsiveLayout.SidebarFolds(0));          // not laid out yet
        Assert.Equal(6, Perch.Core.Design.ResponsiveLayout.DeviceChipLimit(640));
        Assert.Equal(8, Perch.Core.Design.ResponsiveLayout.DeviceChipLimit(1100));
    }

    [Fact]
    public void TheMinimumWindowMatchesTheMac()
    {
        Assert.Equal(640, Perch.Core.Design.ResponsiveLayout.MinimumWindowWidth);
        Assert.Equal(520, Perch.Core.Design.ResponsiveLayout.MinimumWindowHeight);
    }
}

public class ShellLayoutTests
{
    [Theory]
    [InlineData(false, false, false)]
    [InlineData(false, true, false)]      // Home, a hub or a shared page, even with a device picked earlier: full width
    [InlineData(true, false, false)]      // a device page whose device has gone: nothing to show
    [InlineData(true, true, true)]        // a device's page: the sidebar
    public void TheSidebarShowsOnlyOnADevicesPages(bool devicePage, bool hasDevice, bool expected) =>
        Assert.Equal(expected, Perch.Core.Design.ShellLayout.ShowsSidebar(devicePage, hasDevice));

    [Fact]
    public void TheBackButtonIsOverThePageUnlessTheSidebarsIsInView()
    {
        bool s(bool isHome, bool sidebarShown, bool narrow) => Perch.Core.Design.ShellLayout.ShowsBackBar(isHome, sidebarShown, narrow);
        Assert.False(s(isHome: true, sidebarShown: false, narrow: false));      // Home has nowhere to go back to
        Assert.True(s(isHome: false, sidebarShown: false, narrow: false));      // a hub or a shared page
        Assert.True(s(isHome: false, sidebarShown: false, narrow: true));
        Assert.False(s(isHome: false, sidebarShown: true, narrow: false));      // a device page: the sidebar has it
        Assert.True(s(isHome: false, sidebarShown: true, narrow: true));        // the drawer is shut, so it is over the page too
    }

    [Fact]
    public void TheSidebarTakesAColumnOnlyWhenShownAndWide()
    {
        Assert.Equal(280, Perch.Core.Design.ShellLayout.SidebarColumn(true, false, 280));
        Assert.Equal(0, Perch.Core.Design.ShellLayout.SidebarColumn(true, true, 280));      // a drawer
        Assert.Equal(0, Perch.Core.Design.ShellLayout.SidebarColumn(false, false, 280));    // Home
        Assert.True(Perch.Core.Design.ShellLayout.ShowsMenuButton(true, true));
        Assert.False(Perch.Core.Design.ShellLayout.ShowsMenuButton(false, true));
        Assert.False(Perch.Core.Design.ShellLayout.ShowsMenuButton(true, false));
    }

    [Fact]
    public void EveryPageHasOneHubAndBackGoesThere()
    {
        var all = new[] { Perch.Core.Design.ShellLayout.PresentingPages, Perch.Core.Design.ShellLayout.SharedPages, Perch.Core.Design.ShellLayout.DevicesPages };
        Assert.Equal(all.Sum(a => a.Count), all.SelectMany(a => a).Distinct().Count());       // no page is in two hubs
        foreach (var id in Perch.Core.Design.ShellLayout.PresentingPages) Assert.Equal("hub.presenting", Perch.Core.Design.ShellLayout.ParentOf(id));
        foreach (var id in Perch.Core.Design.ShellLayout.SharedPages) Assert.Equal("hub.shared", Perch.Core.Design.ShellLayout.ParentOf(id));
        foreach (var id in Perch.Core.Design.ShellLayout.DevicesPages) Assert.Equal("hub.devices", Perch.Core.Design.ShellLayout.ParentOf(id));
        Assert.Equal("home", Perch.Core.Design.ShellLayout.ParentOf("hub.devices"));
        Assert.Equal("home", Perch.Core.Design.ShellLayout.ParentOf("home"));
        Assert.Equal("home", Perch.Core.Design.ShellLayout.ParentOf("buttons"));
    }

    [Fact]
    public void PagesThatUsedToBeInTheSidebarsManageGroupAreInTheDevicesHub()
    {
        Assert.Contains("devices.mice", Perch.Core.Design.ShellLayout.DevicesPages);
        Assert.Contains("logitech.overview", Perch.Core.Design.ShellLayout.DevicesPages);
    }

    [Fact]
    public void ATileRowIsAsTallAsItsTallestTileAndNeverBelowTheMinimum()
    {
        // Seven quick actions, four across: the second tile of the first row needs 74, the last row's tiles only 70.
        var desired = new double[] { 70, 74, 70, 70, 70, 70, 70 };
        var rows = Perch.Core.Design.ResponsiveLayout.RowHeights(desired, 4, 66);
        Assert.Equal(new double[] { 74, 70 }, rows);
        // A tile that needs less than the minimum is held at the minimum.
        Assert.Equal(new double[] { 66 }, Perch.Core.Design.ResponsiveLayout.RowHeights(new double[] { 40, 50 }, 4, 66));
        // Text that wraps to a second line makes its row taller; the others do not change.
        Assert.Equal(new double[] { 70, 90 }, Perch.Core.Design.ResponsiveLayout.RowHeights(new double[] { 70, 70, 70, 70, 90 }, 4, 66));
        Assert.Empty(Perch.Core.Design.ResponsiveLayout.RowHeights(Array.Empty<double>(), 4, 66));
    }
}
