using Perch.Core.Actions;
using Perch.Core.Catalog;
using Perch.Core.Config;
using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

/// <summary>A keyboard shortcut recorded on a Mac runs on Windows: Command acts as Ctrl, Option as Alt, through the same key table the hot keys use.</summary>
public class MacShortcutTests
{
    public MacShortcutTests() => PointerKinds.Register();

    private static ActionSpec Mac(int code, params string[] mods) => new(ActionKinds.Shortcut) { KeyCode = code, Modifiers = mods.ToList() };

    [Fact]
    public void CommandCBecomesCtrlC()
    {
        Assert.Equal("ctrl+c", MacShortcuts.ToChordText(8, new[] { "command" }));
        var plan = Assert.IsType<ChordPlan>(ActionPlanner.Plan(Mac(8, "command")));
        Assert.Equal(new ushort[] { VirtualKeys.LControl, (ushort)'C' }, plan.Keys);
    }

    [Fact]
    public void OptionIsAltAndShiftIsShift()
    {
        Assert.Equal("ctrl+alt+shift+t", MacShortcuts.ToChordText(17, new[] { "shift", "option", "command" }));
        Assert.Equal("alt+left", MacShortcuts.ToChordText(123, new[] { "option" }));
    }

    [Fact]
    public void ControlIsCtrlUnlessCommandIsAlsoHeld()
    {
        Assert.Equal("ctrl+right", MacShortcuts.ToChordText(124, new[] { "control" }));
        Assert.Equal("ctrl+win+right", MacShortcuts.ToChordText(124, new[] { "control", "command" }));
    }

    [Fact]
    public void FnAndUnknownNamesAreIgnoredAndNoModifiersIsFine()
    {
        Assert.Equal("f5", MacShortcuts.ToChordText(96, new[] { "fn" }));
        Assert.Equal("space", MacShortcuts.ToChordText(49, null));
    }

    [Fact]
    public void AKeyWindowsHasNoMatchForIsNotRunnable()
    {
        Assert.Null(MacShortcuts.ToChordText(9999, new[] { "command" }));
        Assert.False(ActionPlanner.IsRunnable(Mac(9999, "command")));
        Assert.Null(MacShortcuts.ToChordText(null, new[] { "command" }));
    }

    [Fact]
    public void EveryKeyTheTableKnowsIsRunnableAsAShortcut()
    {
        foreach (var code in MacKeyMap.KnownMacCodes)
        {
            var text = MacShortcuts.ToChordText(code, new[] { "command" });
            Assert.NotNull(text);
            Assert.NotNull(VirtualKeys.ParseChord(text));
            Assert.True(ActionPlanner.IsRunnable(Mac(code, "command")), $"Mac key {code}: {text}");
        }
    }

    [Fact]
    public void AWindowsTargetWinsOverAMacKey()
    {
        var a = Mac(8, "command");
        a.Target = "ctrl+alt+t";
        var plan = Assert.IsType<ChordPlan>(ActionPlanner.Plan(a));
        Assert.Equal(new ushort[] { VirtualKeys.LControl, VirtualKeys.LMenu, (ushort)'T' }, plan.Keys);
    }

    [Fact]
    public void ACatalogueShortcutStillUsesItsWindowsVersion()
    {
        // A Mac "copy" carries both a key code and the preset: the preset's Windows version is used, as before.
        var copy = ActionCatalog.SpecFor("copy");
        Assert.NotNull(copy);
        Assert.IsType<ChordPlan>(ActionPlanner.Plan(copy!));
    }

    [Fact]
    public void ATranslatedShortcutHasATitleThatSaysWhatItDoes()
    {
        Assert.Equal("Shortcut ctrl+c", ActionCatalog.Title(Mac(8, "command")));
    }

    [Fact]
    public void ASavedWindowsShortcutIsTextTheRecorderCanShowAgain()
    {
        var spec = ActionCatalog.SpecFor(ActionCatalog.Shortcut, "ctrl+shift+tab")!;
        Assert.Equal("Ctrl + Shift + Tab", ChordText.Describe(spec.Target));
        Assert.True(ActionPlanner.IsRunnable(spec));
    }
}
