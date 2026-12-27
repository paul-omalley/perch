using Perch.Core;
using Xunit;

namespace Perch.Core.Tests;

public class ShortcutTranslatorTests
{
    private const ushort Win = 0x5B, LAlt = 0xA4, Shift = 0x10, Ctrl = 0x11, LCtrl = 0xA2, LShift = 0xA0;
    private static readonly TranslationSettings On = new() { Enabled = true };

    private static IReadOnlyList<KeyStroke>? Press(ShortcutTranslator t, char key, TranslationSettings? s = null, string app = "notepad.exe", params ushort[] held) =>
        t.Handle(key, true, s ?? On, app, vk => held.Contains(vk));

    /// <summary>What the app receives: the keys pressed, without the masking key.</summary>
    private static string Downs(IReadOnlyList<KeyStroke>? sent) =>
        string.Join(" ", sent!.Where(k => k.Down && k.Vk != 0xE8).Select(k => k.Vk.ToString("X2")));

    [Fact]
    public void Windows_key_and_C_copies_and_the_release_is_swallowed()
    {
        var t = new ShortcutTranslator();
        var sent = Press(t, 'C', held: Win)!;
        Assert.Equal("A2 43 5B", Downs(sent));
        Assert.Equal(new KeyStroke(Win, false), sent[2]);      // lifted before Ctrl goes down
        Assert.Empty(t.Handle('C', false, On, "notepad.exe", _ => false)!);
        Assert.Null(t.Handle('C', false, On, "notepad.exe", _ => false));
    }

    [Fact]
    public void Leaves_other_presses_alone()
    {
        var t = new ShortcutTranslator();
        Assert.Null(Press(t, 'C'));
        Assert.Null(Press(t, 'E', held: Win));
        Assert.Null(Press(t, 'C', held: new[] { Win, Ctrl }));
        Assert.Null(Press(t, 'C', new TranslationSettings(), held: Win));
        Assert.Null(Press(t, 'C', app: "mstsc.exe", held: Win));
        Assert.Null(Press(t, 'C', app: "(unknown)", held: Win));
    }

    [Fact]
    public void Terminals_get_the_shifted_copy_and_keep_the_rest()
    {
        var t = new ShortcutTranslator();
        Assert.Equal("A2 A0 43 5B", Downs(Press(t, 'C', app: "WindowsTerminal.exe", held: Win)));
        Assert.Null(Press(t, 'Z', app: "cmd.exe", held: Win));
    }

    [Fact]
    public void Redo_drops_Shift_and_puts_it_back()
    {
        var sent = Press(new ShortcutTranslator(), 'Z', held: new[] { Win, Shift })!;
        Assert.Equal(new KeyStroke(LShift, false), sent[2]);      // after the masking key
        Assert.Equal("A2 59 5B A0", Downs(sent));
    }

    [Fact]
    public void Quit_is_Alt_F4_once_however_long_it_is_held()
    {
        var t = new ShortcutTranslator();
        Assert.Equal("A4 73 5B", Downs(Press(t, 'Q', held: Win)));
        Assert.Empty(Press(t, 'Q', held: Win)!);
    }

    [Fact]
    public void Tab_holds_the_app_switcher_until_the_key_is_let_go()
    {
        var t = new ShortcutTranslator();
        Assert.Equal("A4 09", Downs(Press(t, '\t', held: Win)));
        Assert.Null(t.Handle(0x09, true, On, "explorer.exe", _ => false));          // further Tabs go straight through
        Assert.Empty(t.Handle(Win, true, On, "explorer.exe", _ => false)!);         // the key repeating
        Assert.Equal(new[] { new KeyStroke(LAlt, false) }, t.Handle(Win, false, On, "explorer.exe", _ => false));
        Assert.Empty(t.Reset());
    }

    [Fact]
    public void Alt_can_be_the_command_key()
    {
        var alt = On with { UseAlt = true };
        var t = new ShortcutTranslator();
        Assert.Equal("A2 56 A4", Downs(Press(t, 'V', alt, held: LAlt)));
        t.Handle('V', false, alt, "notepad.exe", _ => false);
        Assert.Null(Press(t, 'V', alt, held: Win));
        Assert.Null(Press(t, '\t', alt, held: LAlt));
    }

    [Fact]
    public void Arrows_only_when_asked()
    {
        var t = new ShortcutTranslator();
        Assert.Null(t.Handle(0x25, true, On, "notepad.exe", vk => vk == Win));
        Assert.Equal("24 5B", Downs(t.Handle(0x25, true, On with { Arrows = true }, "notepad.exe", vk => vk == Win)));
        Assert.Equal("A2 23 5B", Downs(t.Handle(0x28, true, On with { Arrows = true }, "notepad.exe", vk => vk == Win)));
    }

    [Fact]
    public void A_changed_key_does_what_it_was_given()
    {
        var s = On.WithChange("r", "ctrl+shift+r").WithChange("c", "none").WithChange("shift+s", "ctrl+s");
        var t = new ShortcutTranslator();
        Assert.Equal("A2 A0 52 5B", Downs(Press(t, 'R', s, held: Win)));
        Assert.Null(Press(t, 'C', s, held: Win));
        var sent = Press(t, 'S', s, held: new[] { Win, Shift })!;      // Shift is lifted and put back
        Assert.Equal(new KeyStroke(LShift, false), sent[2]);      // after the masking key
        Assert.Equal("A2 53 5B A0", Downs(sent));
    }

    [Fact]
    public void A_change_back_to_the_built_in_behaviour_is_forgotten()
    {
        var s = On.WithChange("c", "ctrl+k");
        Assert.Equal("c=ctrl+k", s.Changes);
        Assert.Equal("", s.WithChange("c", "ctrl+c").Changes);
        Assert.Equal("", s.WithChange("c", null).Changes);
    }

    [Fact]
    public void Letting_go_of_the_command_key_first_types_nothing()
    {
        var t = new ShortcutTranslator();
        Press(t, 'V', held: Win);
        Assert.Empty(Press(t, 'V')!);
        Assert.Empty(t.Handle('V', false, On, "notepad.exe", _ => false)!);
        Assert.Null(Press(t, 'V'));
    }

    [Fact]
    public void Settings_survive_a_round_trip_and_bad_files()
    {
        Assert.Equal(On with { Arrows = true }, TranslationSettings.Parse((On with { Arrows = true }).ToJson()));
        Assert.False(TranslationSettings.Parse("not json").Enabled);
    }
}
