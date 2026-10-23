using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

public class PresentingShortcutsTests
{
    private static Dictionary<PresentingTool, HotKeySpec?> Wanted(KeepAwakeSettings? k = null, DesktopSettings? d = null, MirrorSettings? m = null, KeystrokeSettings? s = null)
        => PresentingShortcuts.Wanted(k ?? new KeepAwakeSettings(), d ?? new DesktopSettings(), m ?? new MirrorSettings(), s ?? new KeystrokeSettings());

    [Fact]
    public void NoToolHasADefaultShortcut()
    {
        var wanted = Wanted();
        Assert.Equal(5, wanted.Count);
        Assert.All(wanted.Values, v => Assert.Null(v));
    }

    [Fact]
    public void EachToolReadsItsOwnSettingsFields()
    {
        var wanted = Wanted(
            new KeepAwakeSettings { ToggleKeyCode = 40, ToggleModifiers = new() { "control" } },                        // K
            new DesktopSettings { HideDesktopKeyCode = 38, HideDesktopModifiers = new() { "control", "option" }, DimKeyCode = 2, DimModifiers = new() { "shift", "command" } },
            new MirrorSettings { ToggleKeyCode = 46, ToggleModifiers = new() { "option" } },                           // M
            new KeystrokeSettings { ToggleKeyCode = 40, ToggleModifiers = new() { "control", "shift" } });
        Assert.Equal((ushort)0x4B, wanted[PresentingTool.KeepAwake]!.Value.Vk);
        Assert.Equal((ushort)0x4A, wanted[PresentingTool.HideDesktop]!.Value.Vk);
        Assert.Equal((ushort)0x44, wanted[PresentingTool.FocusDim]!.Value.Vk);
        Assert.Equal((ushort)0x4D, wanted[PresentingTool.Mirror]!.Value.Vk);
        Assert.Equal((ushort)0x4B, wanted[PresentingTool.Keystrokes]!.Value.Vk);
        Assert.NotEqual(wanted[PresentingTool.KeepAwake], wanted[PresentingTool.Keystrokes]);          // same key, different modifiers
        Assert.True((wanted[PresentingTool.Mirror]!.Value.Modifiers & MacKeyMap.ModAlt) != 0);        // Option is Alt
        Assert.True((wanted[PresentingTool.FocusDim]!.Value.Modifiers & MacKeyMap.ModWin) != 0);      // Command is the Windows key
    }

    [Fact]
    public void AMacKeyWindowsHasNoMatchForMeansNoShortcut()
    {
        var wanted = Wanted(k: new KeepAwakeSettings { ToggleKeyCode = 9999, ToggleModifiers = new() { "control" } });
        Assert.Null(wanted[PresentingTool.KeepAwake]);
    }

    [Fact]
    public void TheNamesAreThePlainOnes()
    {
        Assert.Equal("Keep Awake", PresentingShortcuts.Title(PresentingTool.KeepAwake));
        Assert.Equal("Focus Dim", PresentingShortcuts.Title(PresentingTool.FocusDim));
        Assert.Equal("Keystrokes", PresentingShortcuts.Title(PresentingTool.Keystrokes));
    }

    [Fact]
    public void TwoToolsWithTheSameShortcutAreToldApart()
    {
        var same = new List<string> { "control" };
        var wanted = Wanted(new KeepAwakeSettings { ToggleKeyCode = 40, ToggleModifiers = same }, m: new MirrorSettings { ToggleKeyCode = 40, ToggleModifiers = same });
        Assert.Null(PresentingShortcuts.ClashText(PresentingTool.KeepAwake, wanted));                       // the earlier tool keeps it
        Assert.Equal("Keep Awake already uses that shortcut. Choose a different one.", PresentingShortcuts.ClashText(PresentingTool.Mirror, wanted));
        Assert.Null(PresentingShortcuts.ClashText(PresentingTool.Keystrokes, wanted));
    }

    // ---- the slot: the planner's decisions applied through a fake registrar

    private sealed class Registrar
    {
        public readonly List<string> Calls = new();
        public bool Accept = true;
        public int Error = 1409;
        public (bool, int) Register(HotKeySpec s) { Calls.Add("register " + s.Vk); return (Accept, Accept ? 0 : Error); }
        public void Unregister() => Calls.Add("unregister");
    }

    private static readonly HotKeySpec A = new(0x4B, MacKeyMap.ModControl | MacKeyMap.ModNoRepeat);
    private static readonly HotKeySpec B = new(0x4C, MacKeyMap.ModAlt | MacKeyMap.ModNoRepeat);

    [Fact]
    public void ANewShortcutIsRegisteredOnceAndLeftAloneWhileItIsUnchanged()
    {
        var slot = new HotKeySlot(); var r = new Registrar();
        slot.Apply(A, r.Register, r.Unregister);
        slot.Apply(A, r.Register, r.Unregister);                       // every config change calls Apply
        Assert.Equal(new[] { "register 75" }, r.Calls);
        Assert.Equal(A, slot.Registered);
        Assert.Null(slot.Problem);
    }

    [Fact]
    public void AShortcutChangedBySyncIsRegisteredAgainAndAClearedOneIsGivenBack()
    {
        var slot = new HotKeySlot(); var r = new Registrar();
        slot.Apply(A, r.Register, r.Unregister);
        slot.Apply(B, r.Register, r.Unregister);
        Assert.Equal(B, slot.Registered);
        slot.Apply(null, r.Register, r.Unregister);
        Assert.Null(slot.Registered);
        Assert.Equal(new[] { "register 75", "register 76", "unregister" }, r.Calls);
        slot.Apply(null, r.Register, r.Unregister);                    // nothing set: nothing to do
        Assert.Equal(3, r.Calls.Count);
    }

    [Fact]
    public void ARefusedShortcutShowsAProblemAndIsNotAskedForAgainUntilItChanges()
    {
        var slot = new HotKeySlot(); var r = new Registrar { Accept = false };
        slot.Apply(A, r.Register, r.Unregister);
        Assert.Contains("Another program", slot.Problem);
        Assert.Null(slot.Registered);
        slot.Apply(A, r.Register, r.Unregister);
        slot.Apply(A, r.Register, r.Unregister);
        Assert.Single(r.Calls);                                        // not retried on every config change
        r.Accept = true;
        slot.Apply(B, r.Register, r.Unregister);                       // a different one is tried
        Assert.Equal(B, slot.Registered);
        Assert.Null(slot.Problem);
        slot.Apply(null, r.Register, r.Unregister);
        Assert.Null(slot.Problem);
    }

    [Fact]
    public void AnOtherErrorGivesTheGeneralWords()
    {
        var slot = new HotKeySlot(); var r = new Registrar { Accept = false, Error = 5 };
        slot.Apply(A, r.Register, r.Unregister);
        Assert.StartsWith("Windows would not let Perch", slot.Problem);
    }

    [Fact]
    public void AClashWithAnotherPerchToolIsNotAskedForAndComesBackWhenTheClashGoes()
    {
        var slot = new HotKeySlot(); var r = new Registrar();
        slot.Apply(A, r.Register, r.Unregister, "Keep Awake already uses that shortcut. Choose a different one.");
        Assert.Empty(r.Calls);
        Assert.Equal("Keep Awake already uses that shortcut. Choose a different one.", slot.Problem);
        slot.Apply(A, r.Register, r.Unregister, null);                 // the other tool changed its shortcut
        Assert.Equal(A, slot.Registered);
        Assert.Null(slot.Problem);
        slot.Apply(A, r.Register, r.Unregister, "x");                  // a clash appears for one that was registered: it is given back
        Assert.Null(slot.Registered);
        Assert.Equal(new[] { "register 75", "unregister" }, r.Calls);
    }
}
