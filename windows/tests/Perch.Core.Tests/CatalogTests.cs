using Perch.Core.Actions;
using Perch.Core.Catalog;
using Perch.Core.Config;
using Xunit;

namespace Perch.Core.Tests;

public class CatalogTests
{
    [Fact]
    public void CatalogMatchesTheMacCount() => Assert.Equal(157, ActionCatalog.Entries.Count);

    [Fact]
    public void IdsAreUnique() =>
        Assert.Equal(ActionCatalog.Entries.Count, ActionCatalog.Entries.Select(e => e.Id).Distinct().Count());

    [Fact]
    public void EveryMacKeystrokeAndSystemEntryHasAWindowsAnswer()
    {
        foreach (var e in ActionCatalog.Entries)
        {
            if (e.Spec is not { } spec) continue;
            if (spec.Kind is not (ActionKinds.Shortcut or ActionKinds.System)) continue;
            var key = spec.Kind == ActionKinds.System ? spec.SystemAction! : e.Id;
            Assert.True(WindowsTable.Map.ContainsKey(key), $"no Windows mapping for catalogue entry '{e.Id}' ({key})");
        }
    }

    [Fact]
    public void EveryTableChordParses()
    {
        foreach (var (id, w) in WindowsTable.Map)
        {
            switch (w)
            {
                case WinAction.Keys k: Assert.NotNull(VirtualKeys.ParseChord(k.Chord)); break;
                case WinAction.Sequence s:
                    foreach (var part in s.Chords.Split(',')) Assert.NotNull(VirtualKeys.ParseChord(part));
                    break;
            }
        }
    }

    [Fact]
    public void TableOnlyMentionsRealCatalogueIdsOrSystemNames()
    {
        var ids = ActionCatalog.Entries.Select(e => e.Id).ToHashSet();
        foreach (var k in WindowsTable.Map.Keys) Assert.Contains(k, ids);
    }

    [Fact]
    public void TheSystemActionsInThePlanAreKnownHelpers()
    {
        var known = new HashSet<string>
        {
            "centreWindow", "typeDate", "typeDateTime", "typeDateLong", "toggleDarkMode", "lock", "sleepDisplay", "screenSaver",
            "openFinder", "openDownloads", "openHome",
            "teleprompterToggle", "teleprompterPlayPause", "teleprompterFaster", "teleprompterSlower",
            "teleprompterBack", "teleprompterForward", "teleprompterPrevSection", "teleprompterNextSection",
        };
        known.UnionWith(WindowLayouts.ByActionId.Keys);                       // the window layouts Perch does itself (WindowLayoutRunner)
        Assert.True(WindowsTable.HelperNames.ToHashSet().SetEquals(known));
    }

    [Theory]
    [InlineData("spaceRight", new ushort[] { VirtualKeys.LControl, VirtualKeys.LWin, 0x27 })]
    [InlineData("copy", new ushort[] { VirtualKeys.LControl, (ushort)'C' })]
    [InlineData("missionControl", new ushort[] { VirtualKeys.LWin, 0x09 })]
    [InlineData("launchpad", new ushort[] { VirtualKeys.LWin })]
    public void SomePresetsMapToTheExpectedKeys(string id, ushort[] keys)
    {
        var spec = ActionCatalog.SpecFor(id)!;
        var plan = Assert.IsType<ChordPlan>(ActionPlanner.Plan(spec));
        Assert.Equal(keys, plan.Keys);
    }

    [Fact]
    public void MacSystemActionPlansUseTheSystemName()
    {
        var plan = Assert.IsType<ChordPlan>(ActionPlanner.Plan(new ActionSpec(ActionKinds.System) { SystemAction = "screenshotWindow" }));
        Assert.Equal(new ushort[] { VirtualKeys.LWin, VirtualKeys.LShift, (ushort)'S' }, plan.Keys);
    }

    [Fact]
    public void MacShortcutWithoutAPresetIsNotRunnable()
    {
        var a = new ActionSpec(ActionKinds.Shortcut) { KeyCode = 124, Modifiers = new() { "control" } };
        Assert.False(ActionPlanner.IsRunnable(a));
        Assert.Contains("macOS", ActionPlanner.WhyNot(a));
    }

    [Fact]
    public void CustomWindowsShortcutUsesItsTarget()
    {
        var a = ActionCatalog.SpecFor("shortcut", "ctrl+alt+t")!;
        var plan = Assert.IsType<ChordPlan>(ActionPlanner.Plan(a));
        Assert.Equal(new ushort[] { VirtualKeys.LControl, VirtualKeys.LMenu, (ushort)'T' }, plan.Keys);
        Assert.False(ActionPlanner.IsRunnable(ActionCatalog.SpecFor("shortcut", "ctrl+nonsense")!));
    }

    [Fact]
    public void MouseMediaAndScrollPlans()
    {
        Assert.Equal(new ClickPlan(0, 2), ActionPlanner.Plan(ActionCatalog.SpecFor("doubleClick")!));
        Assert.Equal(new ClickPlan(3, 1), ActionPlanner.Plan(ActionCatalog.SpecFor("mouseBack")!));
        Assert.Equal(new MediaPlan(VirtualKeys.VolumeUp), ActionPlanner.Plan(ActionCatalog.SpecFor("volumeUp")!));
        Assert.IsType<UnavailablePlan>(ActionPlanner.Plan(ActionCatalog.SpecFor("brightnessUp")!));
        Assert.Equal(new WheelPlan(0, -1), ActionPlanner.Plan(ActionCatalog.SpecFor("scrollDown")!));
        Assert.Equal(new WheelPlan(1, 0), ActionPlanner.Plan(ActionCatalog.SpecFor("scrollRight")!));
    }

    [Fact]
    public void MacOnlyFeaturesAreUnavailableNotFatal()
    {
        foreach (var kind in new[] { ActionKinds.Effects, ActionKinds.PointerSpeed, ActionKinds.ScrollMode, ActionKinds.Gesture, ActionKinds.Haptic })
            Assert.False(ActionPlanner.IsRunnable(new ActionSpec(kind)), kind);
    }

    [Fact]
    public void PressPlanIsRunnableIfEitherHalfIs()
    {
        var press = new ActionSpec(ActionKinds.Press)
        {
            Press = new PressSpec { Actions = { ["short"] = ActionCatalog.SpecFor("copy")!, ["long"] = new ActionSpec(ActionKinds.Effects) } },
        };
        Assert.True(ActionPlanner.IsRunnable(press));
        press.Press!.Actions["short"] = new ActionSpec(ActionKinds.Gesture);
        Assert.False(ActionPlanner.IsRunnable(press));
    }

    [Fact]
    public void SpecForSetsThePresetAndReturnsACopy()
    {
        var a = ActionCatalog.SpecFor("spaceRight")!;
        Assert.Equal("spaceRight", a.Preset);
        Assert.Equal(124, a.KeyCode);
        a.KeyCode = 1;
        Assert.Equal(124, ActionCatalog.SpecFor("spaceRight")!.KeyCode);
    }

    [Fact]
    public void PlainEntryTitlesComeFromTheCatalogue()
    {
        Assert.Equal("Move to space on the right", ActionCatalog.Title(ActionCatalog.SpecFor("spaceRight")!));
        Assert.Equal("Mission Control", ActionCatalog.Title(new ActionSpec(ActionKinds.System) { SystemAction = "missionControl" }));
    }
}
