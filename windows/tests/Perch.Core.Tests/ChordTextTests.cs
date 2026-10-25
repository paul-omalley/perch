using Perch.Core.Actions;
using Xunit;

namespace Perch.Core.Tests;

/// <summary>Shortcut text: made from the keys a person pressed, read back by the planner, and shown the way Windows people read it.</summary>
public class ChordTextTests
{
    [Fact]
    public void KeysPressedBecomeText()
    {
        Assert.Equal("ctrl+alt+t", ChordText.FromKeys(true, true, false, false, (ushort)'T'));
        Assert.Equal("shift+win+s", ChordText.FromKeys(false, false, true, true, (ushort)'S'));
        Assert.Equal("f5", ChordText.FromKeys(false, false, false, false, 0x74));
        Assert.Equal("ctrl+pageup", ChordText.FromKeys(true, false, false, false, 0x21));
        Assert.Equal("shift+num5", ChordText.FromKeys(false, false, true, false, 0x65));
    }

    [Fact]
    public void AModifierOnItsOwnIsNotAShortcutYet()
    {
        Assert.Null(ChordText.FromKeys(true, false, false, false, VirtualKeys.LControl));
        Assert.Null(ChordText.FromKeys(false, false, true, false, 0x10));
        Assert.Null(ChordText.FromKeys(false, false, false, false, 0x5C));
    }

    [Fact]
    public void AKeyWithNoNameIsRefused()
    {
        Assert.Null(ChordText.FromKeys(true, false, false, false, 0xFE));
    }

    [Theory]
    [InlineData("ctrl+alt+t")]
    [InlineData("shift+win+s")]
    [InlineData("ctrl+shift+tab")]
    [InlineData("alt+f4")]
    [InlineData("ctrl+pagedown")]
    [InlineData("ctrl+plus")]
    [InlineData("ctrl+num7")]
    [InlineData("shift+insert")]
    public void TextTheRecorderMakesIsTextThePlannerReads(string chord)
    {
        var keys = VirtualKeys.ParseChord(chord);
        Assert.NotNull(keys);
        // Pressing the keys the chord holds gives back the same chord.
        var key = keys!.Last();
        var text = ChordText.FromKeys(keys.Contains(VirtualKeys.LControl), keys.Contains(VirtualKeys.LMenu), keys.Contains(VirtualKeys.LShift), keys.Contains(VirtualKeys.LWin), key);
        Assert.Equal(chord, text);
    }

    [Theory]
    [InlineData("ctrl+alt+t", "Ctrl + Alt + T")]
    [InlineData("win+shift+s", "Win + Shift + S")]
    [InlineData("ctrl+pageup", "Ctrl + Page Up")]
    [InlineData("f5", "F5")]
    [InlineData("ctrl+num3", "Ctrl + Num 3")]
    [InlineData("ctrl+plus", "Ctrl + +")]
    public void ShortcutsAreShownAsPeopleReadThem(string chord, string shown) => Assert.Equal(shown, ChordText.Describe(chord));

    [Fact]
    public void TextThatIsNotAShortcutIsShownAsItIs()
    {
        Assert.Equal("ctrl+nonsense", ChordText.Describe("  ctrl+nonsense "));
        Assert.Equal("", ChordText.Describe(null));
    }

    [Fact]
    public void EveryKeyNameCanBeReadBack()
    {
        // Each virtual key the parser knows has a name that reads back as the same key.
        foreach (var name in new[] { "a", "z", "0", "9", "f1", "f24", "left", "enter", "esc", "space", "tab", "backspace", "delete", "home", "end", "num0", "grave", "semicolon" })
        {
            var vk = VirtualKeys.ParseChord(name)![0];
            Assert.Equal(vk, VirtualKeys.ParseChord(VirtualKeys.NameFor(vk)!)![0]);
        }
    }
}
