using Perch.Keyboards.Core;
using Xunit;

namespace Perch.Keyboards.Tests;

public class QmkKeycodeTests
{
    [Fact]
    public void BasicKeysAreDrawnWithTheirCaps()
    {
        Assert.Equal(new KeyLabel("", null, KeyKind.None), QmkKeycode.Label(0x0000));
        Assert.Equal(KeyKind.Transparent, QmkKeycode.Label(0x0001).Kind);
        Assert.Equal(new KeyLabel("A", null, KeyKind.Basic), QmkKeycode.Label(0x04));
        Assert.Equal("7", QmkKeycode.Label(0x24).Main);
        Assert.Equal("F13", QmkKeycode.Label(0x68).Main);
        Assert.Equal("KP 1", QmkKeycode.Label(0x59).Main);
        Assert.Equal(KeyKind.Media, QmkKeycode.Label(0xA8).Kind);
        Assert.Equal(KeyKind.System, QmkKeycode.Label(0xA5).Kind);
        Assert.Equal(KeyKind.Mouse, QmkKeycode.Label(0xD1).Kind);
        Assert.Equal("0xF0", QmkKeycode.Label(0xF0).Main);
    }

    [Fact]
    public void TheWindowsKeyIsCalledWinOnWindowsAndCommandOnTheMacStyle()
    {
        Assert.Equal("Win", QmkKeycode.Label(0xE3).Main);
        Assert.Equal("Win", QmkKeycode.Label(0xE3, null, KeyNaming.Windows).Main);
        Assert.Equal("⌘ Cmd", QmkKeycode.Label(0xE3, null, KeyNaming.Mac).Main);
        Assert.Equal("Left Windows key", QmkKeycode.Detail(0xE3));
        Assert.Equal(KeyKind.Modifier, QmkKeycode.Label(0xE3).Kind);
    }

    [Fact]
    public void WrappedModTapAndLayerTapKeysShowBothThings()
    {
        Assert.Equal(new KeyLabel("Ctrl+C", null, KeyKind.Wrapped), QmkKeycode.Label(0x0106));
        Assert.Equal("⌃C", QmkKeycode.Label(0x0106, null, KeyNaming.Mac).Main);
        Assert.Equal(new KeyLabel("A", "Ctrl+Shift", KeyKind.ModTap), QmkKeycode.Label(0x2304));
        Assert.Equal(new KeyLabel("A", "L1", KeyKind.LayerTap), QmkKeycode.Label(0x4104));
        Assert.Equal("RCtrl", QmkKeycode.Label(0x2104 | 0x1000).Sub);
    }

    [Fact]
    public void LayerMacroAndCustomKeysAreNamed()
    {
        Assert.Equal("MO 1", QmkKeycode.Label(0x5221).Main);
        Assert.Equal("TG 2", QmkKeycode.Label(0x5262).Main);
        Assert.Equal("TT 3", QmkKeycode.Label(0x52C3).Main);
        Assert.Equal(new KeyLabel("M4", null, KeyKind.Macro), QmkKeycode.Label(0x7704));
        Assert.Equal("LgtMod", QmkKeycode.Label(0x7E00, new[] { "LgtMod" }).Main);
        Assert.Equal("Custom 5", QmkKeycode.Label(0x7E05, new[] { "LgtMod" }).Main);
        Assert.Equal(KeyKind.Lighting, QmkKeycode.Label(0x7820).Kind);
        Assert.Equal(KeyKind.Quantum, QmkKeycode.Label(0x7C73).Kind);
        Assert.Equal("Caps Word", QmkKeycode.Label(0x7C73).Main);
    }

    [Fact]
    public void TheInspectorSaysWhatAKeyDoes()
    {
        Assert.Equal("No key: pressing it does nothing.", QmkKeycode.Detail(0));
        Assert.Equal("Layer 1 while held.", QmkKeycode.Detail(0x5221));
        Assert.Equal("Runs macro 4 (see the Macros page).", QmkKeycode.Detail(0x7704));
        Assert.Equal("Toggle RGB Matrix or Light mode control", QmkKeycode.Detail(0x7E00, new[] { ("Light mode", (string?)"Toggle RGB Matrix or Light mode control") }));
        Assert.Equal("Tap: Letter A. Hold: Ctrl.", QmkKeycode.Detail(0x2104));
    }

    [Fact]
    public void CombinationsAreBuiltFromModifiersAndAKey()
    {
        Assert.Equal((ushort)0x0106, QmkKeycode.Wrap(0x06, KeyMods.Control));
        Assert.Equal((ushort)0x0306, QmkKeycode.Wrap(0x06, KeyMods.Control | KeyMods.Shift));
        Assert.Equal((ushort)0x2106, QmkKeycode.ModTap(0x06, KeyMods.Control));
        Assert.Equal((ushort)0x4106, QmkKeycode.LayerTap(0x06, 1));
        Assert.Equal((ushort)0x1106, QmkKeycode.Wrap(0x06, KeyMods.Control | KeyMods.Right));
    }

    [Fact]
    public void ThePickerOffersLayersMacrosAndTheKeyboardsOwnKeys()
    {
        var groups = QmkKeycode.Groups(4, 16, new[] { ("Light mode", (string?)"LgtMod", (string?)"Toggle") });
        var titles = groups.Select(g => g.Title).ToList();
        Assert.Contains("Letters", titles);
        Assert.Contains("Layers", titles);
        Assert.Contains("Macros", titles);
        Assert.Contains("This keyboard", titles);
        Assert.Contains("Advanced", titles);
        Assert.Equal(24, groups.Single(g => g.Title == "Layers").Items.Count);            // six kinds for each of four layers
        Assert.Equal(16, groups.Single(g => g.Title == "Macros").Items.Count);
        Assert.Equal(26, groups.Single(g => g.Title == "Letters").Items.Count);
        Assert.Equal((ushort)0x7E00, groups.Single(g => g.Title == "This keyboard").Items[0].Code);
        Assert.Equal((ushort)0x7704, groups.Single(g => g.Title == "Macros").Items[4].Code);
        // Only layers that exist are offered.
        Assert.DoesNotContain(groups.Single(g => g.Title == "Layers").Items, i => i.Code == 0x5224);
        Assert.DoesNotContain("Macros", QmkKeycode.Groups(4, 0).Select(g => g.Title));
        Assert.DoesNotContain("This keyboard", QmkKeycode.Groups(4, 0).Select(g => g.Title));
    }

    [Fact]
    public void EveryItemInThePickerReadsBackToItsOwnLabel()
    {
        foreach (var item in QmkKeycode.Groups(4, 16).SelectMany(g => g.Items))
        {
            var label = QmkKeycode.Label(item.Code);
            Assert.NotEqual(KeyKind.Unknown, label.Kind);
        }
    }

    [Fact]
    public void SearchNarrowsTheListByCapOrDescription()
    {
        var groups = QmkKeycode.Groups(4, 16);
        var vol = QmkKeycode.Search(groups, "volume").SelectMany(g => g.Items).Select(i => i.Code).ToList();
        Assert.Contains((ushort)0xA9, vol);
        Assert.Contains((ushort)0xAA, vol);
        Assert.DoesNotContain((ushort)0x04, vol);
        Assert.Contains((ushort)0x7704, QmkKeycode.Search(groups, "m4").SelectMany(g => g.Items).Select(i => i.Code));
        Assert.Single(QmkKeycode.Search(groups, "letter q").SelectMany(g => g.Items));
        Assert.Empty(QmkKeycode.Search(groups, "zzzzzz"));
        Assert.Equal(groups.Count, QmkKeycode.Search(groups, "  ").Count);
    }

    [Fact]
    public void BootAndEraseCodesAskFirst()
    {
        Assert.NotNull(KeyGuards.ConfirmationFor(0x7C00));
        Assert.NotNull(KeyGuards.ConfirmationFor(0x7C03));
        Assert.NotNull(KeyGuards.ConfirmationFor(0x7C01));
        Assert.Null(KeyGuards.ConfirmationFor(0x04));
        Assert.Null(KeyGuards.ConfirmationFor(0x7C73));
        foreach (var code in QmkKeycode.Hazardous) Assert.NotNull(KeyGuards.ConfirmationFor(code));
    }
}
