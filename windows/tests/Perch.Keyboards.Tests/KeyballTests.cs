using Perch.Keyboards.Core;
using Xunit;

namespace Perch.Keyboards.Tests;

/// <summary>The Keyball61 (QMK split with a trackball, Yowkees firmware): its embedded definition, its four ball layouts, its own keycodes.</summary>
public class KeyballTests
{
    private static ViaDefinition Keyball() => ViaDefinition.Parse(DefinitionLocator.Bundled(0x5957, 0x0100)!);

    [Fact]
    public void TheDefinitionShipsAndIsForTheKeyball()
    {
        var d = Keyball();
        Assert.Contains("5957-0100", DefinitionLocator.BundledKeys());
        Assert.Equal((0x5957, 0x0100), (d.VendorId, d.ProductId));
        Assert.Equal((10, 8), (d.MatrixRows, d.MatrixCols));
        Assert.Equal("Keyball61", d.Name);
        Assert.Equal("kbd-5957-0100", ViaDefinitionImport.Kind(0x5957, 0x0100));
        Assert.Equal("Keyball61", ViaDefinitionImport.DisplayName(0x5957, 0x0100, d.Name));
        Assert.Equal("Keyball61", ViaDefinitionImport.DisplayName(0x5957, 0x0100, "whatever"));
        Assert.Equal(0, d.EncoderCount);
        Assert.NotNull(DefinitionLocator.Find(0x5957, 0x0100, Array.Empty<string>()));
    }

    [Fact]
    public void TheBallAvailabilityIsOneOptionWithFourChoices()
    {
        var d = Keyball();
        Assert.Single(d.Labels);
        Assert.Equal("Ball availability", d.Labels[0].Name);
        Assert.Equal(new[] { "None", "Right", "Left", "Dual" }, d.Labels[0].Choices);
        Assert.Equal(new[] { 4 }, d.OptionChoiceCounts);
        Assert.Equal(new[] { 2 }, d.SelectedOptions(2));
        Assert.Equal(3u, d.PackOptions(new[] { 3 }));
    }

    [Theory]
    [InlineData(0)]
    [InlineData(1)]
    [InlineData(2)]
    [InlineData(3)]
    public void EachBallChoiceDrawsEachMatrixPositionAtMostOnceAndInsideTheMatrix(int choice)
    {
        var d = Keyball();
        var keys = d.VisibleKeys(new[] { choice });
        Assert.NotEmpty(keys);
        Assert.Equal(keys.Count, keys.Select(k => (k.Row, k.Col)).Distinct().Count());
        Assert.All(keys, k => { Assert.InRange(k.Row, 0, 9); Assert.InRange(k.Col, 0, 7); });
        // Two halves: left rows 0 to 4, right rows 5 to 9.
        Assert.Contains(keys, k => k.Row < 5);
        // Drawn sensibly: finite, positive-sized, none off in space.
        var box = ViaDefinition.Bounds(keys);
        Assert.InRange(box.W, 10, 40);
        Assert.InRange(box.H, 3, 12);
    }

    [Fact]
    public void TheBallChoicesRemoveTheKeysTheBallTakesTheRoomOf()
    {
        var d = Keyball();
        int Count(int c) => d.VisibleKeys(new[] { c }).Count;
        // Fifty-eight keys are always there; with no ball both halves have their six extra keys; a ball on one side gives up that side's three (so the
        // Keyball61 is the one with a ball on the right or the left); two balls give up all six.
        Assert.Equal(64, Count(0));
        Assert.Equal(61, Count(1));
        Assert.Equal(61, Count(2));
        Assert.Equal(58, Count(3));
        // The left-ball choice has the right half's three extra keys, the right-ball choice the left half's.
        Assert.Equal(3, d.VisibleKeys(new[] { 1 }).Count(k => k.Row < 5 && (k.Col is 4 or 2 or 5) && d.Keys.All(b => b.Row != k.Row || b.Col != k.Col)));
        Assert.Equal(3, d.VisibleKeys(new[] { 2 }).Count(k => k.Row >= 5 && (k.Col is 4 or 2 or 5) && d.Keys.All(b => b.Row != k.Row || b.Col != k.Col)));
    }

    [Fact]
    public void TheThumbClusterIsRotatedAndSitsBelowTheMainKeys()
    {
        var d = Keyball();
        var keys = d.VisibleKeys(new[] { 0 });
        var rotated = keys.Where(k => k.R != 0).ToList();
        Assert.Equal(4, rotated.Count);
        Assert.Equal(new[] { -20.0, -10.0, 10.0, 20.0 }, rotated.Select(k => k.R).OrderBy(r => r));
        var top = keys.Where(k => k.R == 0).Max(k => k.Center().Y);
        Assert.All(rotated, k => Assert.True(k.Center().Y > top - 1.5));
        // Left thumbs are on the left of the board, right thumbs on the right.
        Assert.All(rotated.Where(k => k.Row < 5), k => Assert.True(k.Center().X < 8));
        Assert.All(rotated.Where(k => k.Row >= 5), k => Assert.True(k.Center().X > 8));
        var picture = KeyboardGeometry.Fit(keys, 800, 330);
        Assert.Equal(keys.Count, picture.Shapes.Count);
    }

    [Fact]
    public void TheWholeKeymapBufferIsLayersByRowsByColumnsByTwo()
    {
        var d = Keyball();
        Assert.Equal(8 * 10 * 8 * 2, new ViaKeymap(8, d.MatrixRows, d.MatrixCols).ByteCount);
        var k = new FakeViaKeyboard(layers: 8, rows: 10, cols: 8, macroBytes: 0) { MacroCount = 0 };
        var s = new ViaSession(k) { DefaultTimeoutMs = 20 };
        var state = s.ReadState(d.MatrixRows, d.MatrixCols, 0);
        Assert.Equal(8 * 10 * 8, state.Keymap.Codes.Length);
        Assert.Null(state.WriteBlockedReason);
        Assert.Equal(k.KeyCode(7, 9, 7), state.Keymap.Code(7, 9, 7));
        Assert.Empty(k.Writes);
    }

    [Fact]
    public void TheSixteenKeyballKeysAreAtTheirCodesWithNamesAndNotes()
    {
        var d = Keyball();
        Assert.Equal(16, d.CustomKeycodes.Count);
        var names = new[] { "KBC_RST", "KBC_SAVE", "CPI_I100", "CPI_D100", "CPI_I1K", "CPI_D1K", "SCRL_TO", "SCRL_MO", "SCRL_DVI", "SCRL_DVD", "AML_TO", "AML_I50", "AML_D50", "SSNP_VRT", "SSNP_HOR", "SSNP_FRE" };
        Assert.Equal(names, d.CustomKeycodes.Select(c => c.Name));
        Assert.All(d.CustomKeycodes, c => { Assert.False(string.IsNullOrEmpty(c.ShortName)); Assert.False(string.IsNullOrEmpty(c.Title)); });
        var group = QmkKeycode.Groups(4, 0, d.CustomKeycodes.Select(c => (c.Name, c.ShortName, c.Title)).ToList(), customTitle: KeyboardNotes.CustomGroupTitle(0x5957, 0x0100))
            .Single(g => g.Title == "Keyball");
        for (var i = 0; i < 16; i++)
        {
            Assert.Equal((ushort)(0x7E00 + i), group.Items[i].Code);
            Assert.Equal(d.CustomKeycodes[i].ShortName, group.Items[i].Label);
            Assert.Contains(names[i], group.Items[i].Detail);
        }
        // On a key cap and in the inspector they read by name.
        var shorts = d.CustomKeycodes.Select(c => c.ShortName ?? c.Name).ToList();
        Assert.Equal("KBSave", QmkKeycode.Label(0x7E01, shorts).Main);
        Assert.Equal(KeyKind.Custom, QmkKeycode.Label(0x7E00, shorts).Kind);
        Assert.Contains("CPI", QmkKeycode.Detail(0x7E02, d.CustomKeycodes.Select(c => (c.Name, c.Title)).ToList()));
        // KBC_RST says what it resets.
        var reset = d.CustomKeycodes[0].Title!;
        Assert.Contains("CPI", reset);
        Assert.Contains("scroll", reset);
        Assert.Contains("automatic mouse layer", reset);
        // They are searchable by their name.
        Assert.Contains(QmkKeycode.Search(new[] { group }, "scrl_dvi").SelectMany(g => g.Items), i => i.Code == 0x7E08);
    }

    [Fact]
    public void TheKeyballKeysAreNotTreatedAsDangerous()
    {
        for (ushort code = 0x7E00; code <= 0x7E0F; code++) Assert.Null(KeyGuards.ConfirmationFor(code));
        Assert.Empty(KeyGuards.HazardsIn(Enumerable.Range(0x7E00, 16).Select(c => (ushort)c)));
    }

    [Fact]
    public void TheAlicesSafetyRulesDoNotApplyToTheKeyball()
    {
        var d = Keyball();
        var map = new ViaKeymap(4, 10, 8);
        map.Set(0x0035, 0, 0, 0);                 // a Grave key on layer 0 is only special on the Alice
        Assert.Empty(KeyGuards.ProtectedKeys(0x5957, 0x0100, d, new[] { 0 }, map));
        var assessed = KeyGuards.Assess(0x5957, 0x0100, d, new[] { 0 }, map, new[] { (0, 0, 0, (ushort)0x04) }, Array.Empty<ushort>(), Array.Empty<ushort>());
        Assert.Empty(assessed.Protected);
        // The generic dangerous codes still apply.
        Assert.Single(KeyGuards.Assess(0x5957, 0x0100, d, new[] { 0 }, map, new[] { (0, 0, 0, (ushort)0x7C00) }, Array.Empty<ushort>(), Array.Empty<ushort>()).Hazards);
        // No menu control is a firmware action.
        Assert.All(d.Menus.SelectMany(m => m.Controls), c => Assert.Null(ViaMenuModel.ActionOf(c)));
    }

    [Fact]
    public void ThereIsNoLightingMenuBecauseTheBoardHasNoLeds()
    {
        // Paul's Keyball61 has no LEDs fitted, so offering an underglow menu would only be misleading.
        Assert.Empty(ViaMenuModel.SettingControls(Keyball()));
    }

    [Fact]
    public void TheKeyballPagesCarryTheSplitAndNoMacroNotes()
    {
        Assert.Contains("split", KeyboardNotes.KeysNote(0x5957, 0x0100)!);
        Assert.Contains("CPI", KeyboardNotes.KeysNote(0x5957, 0x0100)!);
        Assert.Contains("KBSave", KeyboardNotes.KeysNote(0x5957, 0x0100)!);
        Assert.Null(KeyboardNotes.KeysNote(0x4F57, 0x4110));
        Assert.Contains("no macro memory", KeyboardNotes.NoMacrosNote(0, 0, 0x5957, 0x0100)!);
        Assert.Contains("no macro memory", KeyboardNotes.NoMacrosNote(16, 0, 0x4F57, 0x4110)!);
        Assert.Null(KeyboardNotes.NoMacrosNote(16, 1207, 0x4F57, 0x4110));
        Assert.Equal("Keyball", KeyboardNotes.CustomGroupTitle(0x5957, 0x0100));
        Assert.Equal("This keyboard", KeyboardNotes.CustomGroupTitle(0x4F57, 0x4110));
    }

    [Fact]
    public void AnUnchangedKeyIsNeverWrittenAgain()
    {
        var k = new FakeViaKeyboard(layers: 4, rows: 10, cols: 8);
        var s = new ViaSession(k) { DefaultTimeoutMs = 20 };
        var state = s.ReadState(10, 8, 0);
        k.Sent.Clear();
        // The layout planner only ever lists differences, so a layout equal to the keyboard writes nothing.
        Assert.Empty(state.Keymap.Clone().Differences(state.Keymap));
        Assert.Empty(k.Writes);
    }

    [Fact]
    public void TheTrackballIsLinkedToTheKeyboardAndOtherBoardsHaveNone()
    {
        Assert.Equal("usb-5957-0100", ViaDefinitionImport.PointerKindFor(0x5957, 0x0100));
        Assert.Null(ViaDefinitionImport.PointerKindFor(0x4F57, 0x4110));
        Assert.Null(ViaDefinitionImport.PointerKindFor(0x3434, 0x08D0));
    }
}
