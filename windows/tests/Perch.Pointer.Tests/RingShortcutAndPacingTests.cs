using System.Text.Json;
using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

/// <summary>The cursor ring's on and off shortcut, how often its frame timer runs, and the settings the ring page keeps compatible.</summary>
public class RingShortcutAndPacingTests
{
    // ---- the shortcut

    [Fact]
    public void TheRingShortcutBecomesAWindowsHotkeyWithOptionAsAltAndCommandAsWin()
    {
        var spec = HotKeySpec.From(40, new[] { "control", "option", "command", "shift" });      // Mac code 40 is K
        Assert.NotNull(spec);
        Assert.Equal((ushort)0x4B, spec!.Value.Vk);
        Assert.Equal(MacKeyMap.ModControl | MacKeyMap.ModAlt | MacKeyMap.ModWin | MacKeyMap.ModShift | MacKeyMap.ModNoRepeat, spec.Value.Modifiers);
    }

    [Fact]
    public void NoKeyOrAKeyWindowsCannotUseMeansNoHotkey()
    {
        Assert.Null(HotKeySpec.From(null, new[] { "control" }));
        Assert.Null(HotKeySpec.From(9999, new[] { "control" }));
        var s = new RingSettings();
        Assert.Null(HotKeySpec.From(s.ToggleKeyCode, s.ToggleModifiers));      // the default: no shortcut
    }

    private static readonly HotKeySpec A = new(0x4B, MacKeyMap.ModControl | MacKeyMap.ModNoRepeat);
    private static readonly HotKeySpec B = new(0x4C, MacKeyMap.ModAlt | MacKeyMap.ModNoRepeat);

    [Fact]
    public void ANewShortcutIsRegistered() => Assert.Equal(HotKeyAction.Register, HotKeyPlanner.Plan(A, null, null));

    [Fact]
    public void AShortcutThatChangedIsRegisteredAgain_AlsoWhenASyncChangedIt() => Assert.Equal(HotKeyAction.Register, HotKeyPlanner.Plan(B, A, null));

    [Fact]
    public void AnUnchangedShortcutIsLeftAlone() => Assert.Equal(HotKeyAction.Nothing, HotKeyPlanner.Plan(A, A, null));

    [Fact]
    public void AClearedShortcutIsGivenBack()
    {
        Assert.Equal(HotKeyAction.Unregister, HotKeyPlanner.Plan(null, A, null));
        Assert.Equal(HotKeyAction.Nothing, HotKeyPlanner.Plan(null, null, null));
        Assert.Equal(HotKeyAction.Nothing, HotKeyPlanner.Plan(null, null, B));
    }

    [Fact]
    public void ARefusedShortcutIsNotAskedForAgainUntilItChanges()
    {
        Assert.Equal(HotKeyAction.Nothing, HotKeyPlanner.Plan(B, null, B));        // another program has it: every config change would otherwise retry and log
        Assert.Equal(HotKeyAction.Register, HotKeyPlanner.Plan(A, null, B));       // a different one is tried
    }

    [Fact]
    public void ProblemTextSaysWhenAnotherProgramHasTheKey()
    {
        Assert.Contains("Another program", HotKeyPlanner.ProblemText(1409));
        Assert.DoesNotContain("Another program", HotKeyPlanner.ProblemText(5));
    }

    [Fact]
    public void TheShortcutAndPinchSettingsRoundTripThroughTheFile()
    {
        var s = new RingSettings { ToggleKeyCode = 40, ToggleModifiers = new() { "control", "option" }, MagnifierPinchZoom = false };
        var copy = s.Clone();
        Assert.Equal(40, copy.ToggleKeyCode);
        Assert.Equal(new[] { "control", "option" }, copy.ToggleModifiers);
        Assert.False(copy.MagnifierPinchZoom);
        var json = JsonSerializer.Serialize(s);
        Assert.Contains("ToggleKeyCode", json);
    }

    // ---- how often the frame timer runs

    [Fact]
    public void NothingHappeningLetsTheTimerRest() =>
        Assert.True(RingPacing.CanRest(frameChanged: false, buttonDown: false, rippleActive: false, settled: true, alphaSettled: true, secondsToAttention: null));

    [Theory]
    [InlineData(true, false, false, true, true)]       // the pointer moved or something differs from what is on screen
    [InlineData(false, true, false, true, true)]       // a button is down
    [InlineData(false, false, true, true, true)]       // a ripple is spreading
    [InlineData(false, false, false, false, true)]     // a click spring or the pulse is still moving
    [InlineData(false, false, false, true, false)]     // the fade has not arrived
    public void AnythingMovingKeepsTheTimerFast(bool changed, bool down, bool ripple, bool settled, bool alphaSettled) =>
        Assert.False(RingPacing.CanRest(changed, down, ripple, settled, alphaSettled, null));

    [Fact]
    public void AnAttentionPulseDueSoonWakesTheTimerInTime()
    {
        Assert.False(RingPacing.CanRest(false, false, false, true, true, 0.05));
        Assert.False(RingPacing.CanRest(false, false, false, true, true, -1));
        Assert.True(RingPacing.CanRest(false, false, false, true, true, 3));
    }

    [Fact]
    public void RestingIsSlowerThanActiveButNoMoreThanAFrameAt60Hz()
    {
        Assert.True(RingPacing.IntervalMs(true) > RingPacing.IntervalMs(false));
        Assert.True(RingPacing.RestMs <= 17);
        Assert.Equal(RingPacing.ActiveMs, RingPacing.IntervalMs(false));
    }

    [Fact]
    public void SecondsToAttentionCountsFromTheLaterOfRestAndTheLastPulse()
    {
        Assert.Null(RingPacing.SecondsToAttention(null, 5, 5));
        Assert.Equal(7, RingPacing.SecondsToAttention(12, 5, 20)!.Value, 6);       // rested 5 s of 12
        Assert.Equal(2, RingPacing.SecondsToAttention(12, 30, 10)!.Value, 6);      // rested long enough, but pulsed 10 s ago
        Assert.True(RingPacing.SecondsToAttention(4, 6, 6)! < 0);                  // due
    }

    // ---- sliders and clamps

    [Fact]
    public void TheSlidersStartWhereTheMacsDoButOlderSavedValuesStillLoad()
    {
        Assert.Equal(20, RingSettings.SliderMinDiameter);
        Assert.Equal(120, RingSettings.SliderMinLensLength);
        var old = new RingSettings { Diameter = 16, MagnifierLength = 80 }.Clamped();
        Assert.Equal(16, old.Diameter);
        Assert.Equal(80, old.MagnifierLength);
        Assert.Equal(16, new RingSettings { Diameter = 4 }.Clamped().Diameter);
        Assert.Equal(80, new RingSettings { MagnifierLength = 10 }.Clamped().MagnifierLength);
    }

    [Theory]
    [InlineData(MagnifierKey.OptionLeft, true)]
    [InlineData(MagnifierKey.OptionRight, true)]
    [InlineData(MagnifierKey.CommandLeft, true)]
    [InlineData(MagnifierKey.CommandRight, true)]
    [InlineData(MagnifierKey.ControlLeft, false)]
    [InlineData(MagnifierKey.ShiftRight, false)]
    [InlineData(MagnifierKey.None, false)]
    public void OnlyAltAndTheWindowsKeyNeedTheMenuMask(MagnifierKey key, bool needs) => Assert.Equal(needs, key.NeedsMenuMask());
}
