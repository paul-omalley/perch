using Perch.Keyboards.Core;
using Xunit;

namespace Perch.Keyboards.Tests;

public class DefinitionTests
{
    private static ViaDefinition Alice() => ViaDefinition.Parse(DefinitionLocator.Bundled(0x4F57, 0x4110)!);

    [Fact]
    public void TheAliceDefinitionShipsAndReads()
    {
        var def = Alice();
        Assert.Equal("QK ALICE", def.Name);
        Assert.Equal(0x4F57, def.VendorId);
        Assert.Equal(0x4110, def.ProductId);
        Assert.Equal((5, 16), (def.MatrixRows, def.MatrixCols));
        Assert.Equal(66, def.Keys.Count);
        Assert.Equal(4, def.Labels.Count);
        Assert.Equal(16, def.CustomKeycodes.Count);
        Assert.Equal(0, def.EncoderCount);
        Assert.Equal("QK Alice Duo", ViaDefinitionImport.DisplayName(0x4F57, 0x4110, def.Name));
        Assert.Contains("4f57-4110", DefinitionLocator.BundledKeys());
    }

    [Fact]
    public void EveryKeyIsInsideTheMatrix()
    {
        var def = Alice();
        var all = def.Keys.Concat(def.OptionKeys.Values.SelectMany(g => g.Values.SelectMany(k => k)));
        Assert.All(all, k => { Assert.InRange(k.Row, 0, def.MatrixRows - 1); Assert.InRange(k.Col, 0, def.MatrixCols - 1); });
    }

    [Fact]
    public void TheLayoutOptionsChangeWhichKeysAreDrawn()
    {
        var def = Alice();
        var counts = def.OptionChoiceCounts;
        Assert.Equal(new[] { 2, 2, 2, 2 }, counts);
        var plain = def.VisibleKeys(new[] { 0, 0, 0, 0 });
        var other = def.VisibleKeys(new[] { 1, 1, 1, 1 });
        Assert.NotEqual(plain.Count, other.Count);
        Assert.True(plain.Count > 60);
        Assert.DoesNotContain(plain, k => k.Decal);
    }

    [Fact]
    public void LayoutOptionsPackAndUnpackWithTheFirstGroupInTheHighestBits()
    {
        var def = Alice();
        Assert.Equal(0b1000u, def.PackOptions(new[] { 1, 0, 0, 0 }));
        Assert.Equal(0b0001u, def.PackOptions(new[] { 0, 0, 0, 1 }));
        Assert.Equal(new[] { 1, 0, 1, 1 }, def.SelectedOptions(0b1011));
        Assert.Equal(0b0000u, def.PackOptions(new[] { 0 }));       // missing groups are the first choice
        for (uint v = 0; v < 16; v++) Assert.Equal(v, def.PackOptions(def.SelectedOptions(v)));
    }

    [Fact]
    public void ARotatedKeyHasRotatedCorners()
    {
        var key = new ViaKey { Row = 0, Col = 0, X = 1, Y = 0, W = 1, H = 1, R = 90, Rx = 0, Ry = 0 };
        var c = key.Corners();
        Assert.Equal(0, c[0].X, 6);
        Assert.Equal(1, c[0].Y, 6);          // (1,0) turned a quarter about the origin is (0,1)
        Assert.Equal((-0.5, 1.5), (Math.Round(key.Center().X, 6), Math.Round(key.Center().Y, 6)));
    }

    [Fact]
    public void BoundsCoverAllTheKeys()
    {
        var keys = new[] { new ViaKey { X = 0, Y = 0 }, new ViaKey { X = 14, Y = 4, W = 2 } };
        Assert.Equal((0.0, 0.0, 16.0, 5.0), ViaDefinition.Bounds(keys));
        Assert.Equal((0.0, 0.0, 0.0, 0.0), ViaDefinition.Bounds(Array.Empty<ViaKey>()));
    }

    [Fact]
    public void TheAliceMenusAreReadAndTheFirmwareControlsAreRecognised()
    {
        var def = Alice();
        Assert.Equal(new[] { "Lighting", "Config" }, def.Menus.Select(m => m.Label));
        var controls = def.Menus.SelectMany(m => m.Controls).ToList();
        Assert.Equal(27, controls.Count);        // 24 settings and three firmware actions
        Assert.Contains(controls, c => c.Address!.Name == "id_cp_eeprom_reset");
        Assert.Contains(controls, c => c.Address!.Name == "id_cp_kbd_reboot");
        Assert.Contains(controls, c => c.Address!.Name == "id_cp_kbd_dfu");
        var color = controls.Single(c => c.Address!.Name == "id_qmk_rgblight_color");
        Assert.Equal(ViaMenuKind.Color, color.Kind);
        Assert.False(ViaMenuCondition.IsShown(color.ShowIf, new Dictionary<string, int> { ["id_qmk_rgblight_effect"] = 0 }));
        Assert.True(ViaMenuCondition.IsShown(color.ShowIf, new Dictionary<string, int> { ["id_qmk_rgblight_effect"] = 1 }));
    }

    [Fact]
    public void ALocatedDefinitionIsTheBundledOneUnlessThePersonSuppliesTheirOwn()
    {
        var folder = Path.Combine(Path.GetTempPath(), "perch-defs-" + Guid.NewGuid().ToString("N"));
        try
        {
            var found = DefinitionLocator.Find(0x4F57, 0x4110, new[] { folder });
            Assert.Equal("built in", found!.Source);
            Assert.Null(DefinitionLocator.Find(0x1234, 0x5678, new[] { folder }));

            var mine = System.Text.Encoding.UTF8.GetBytes("""
            {"name": "MY ALICE", "vendorProductId": 1331118352, "matrix": {"rows": 1, "cols": 1}, "layouts": {"keys": [{"row": 0, "col": 0, "x": 0, "y": 0}]}}
            """);
            DefinitionLocator.Install(mine, 0x4F57, 0x4110, folder);
            var again = DefinitionLocator.Find(0x4F57, 0x4110, new[] { folder });
            Assert.Equal("your definitions folder", again!.Source);
            Assert.Equal("MY ALICE", again.Definition.Name);
        }
        finally { if (Directory.Exists(folder)) Directory.Delete(folder, true); }
    }

    [Fact]
    public void AFileForAnotherKeyboardIsNotKept()
    {
        var folder = Path.Combine(Path.GetTempPath(), "perch-defs-" + Guid.NewGuid().ToString("N"));
        try
        {
            var other = System.Text.Encoding.UTF8.GetBytes("""
            {"name": "OTHER", "vendorId": "0x3434", "productId": "0x08D0", "matrix": {"rows": 1, "cols": 1}, "layouts": {"keymap": [["0,0"]]}}
            """);
            Assert.NotNull(DefinitionLocator.Problem(other, 0x4F57, 0x4110));
            Assert.Throws<InvalidDataException>(() => DefinitionLocator.Install(other, 0x4F57, 0x4110, folder));
            Assert.False(Directory.Exists(folder) && Directory.GetFiles(folder).Length > 0);
            Assert.Null(DefinitionLocator.Problem(other, 0x3434, 0x08D0));
            Assert.NotNull(DefinitionLocator.Problem(System.Text.Encoding.UTF8.GetBytes("nope"), null, null));
            Assert.NotNull(DefinitionLocator.Problem(System.Text.Encoding.UTF8.GetBytes("{\"name\":\"x\",\"layouts\":{\"keys\":[]}}"), null, null));
        }
        finally { if (Directory.Exists(folder)) Directory.Delete(folder, true); }
    }

    [Fact]
    public void AFileNamedForAnotherBoardIsIgnoredWhenLooking()
    {
        var folder = Path.Combine(Path.GetTempPath(), "perch-defs-" + Guid.NewGuid().ToString("N"));
        try
        {
            Directory.CreateDirectory(folder);
            // A Q13 definition dropped in under the Alice's file name must not become the Alice's definition.
            File.WriteAllText(Path.Combine(folder, "4f57-4110.json"), """
            {"name": "OTHER", "vendorId": "0x3434", "productId": "0x08D0", "matrix": {"rows": 1, "cols": 1}, "layouts": {"keymap": [["0,0"]]}}
            """);
            Assert.Equal("built in", DefinitionLocator.Find(0x4F57, 0x4110, new[] { folder })!.Source);
        }
        finally { Directory.Delete(folder, true); }
    }

    [Fact]
    public void DefinitionFileNamesIncludeTheMacsAlternative()
    {
        Assert.Equal(new[] { "4f57-4110.json", "via-def-4f57-4110.json" }, DefinitionLocator.FileNames(0x4F57, 0x4110));
    }
}

public class MenuModelTests
{
    private static ViaDefinition Alice() => ViaDefinition.Parse(DefinitionLocator.Bundled(0x4F57, 0x4110)!);

    [Fact]
    public void TheFirmwareActionsAreNotSettingsAndAreNeverRead()
    {
        var def = Alice();
        var settings = ViaMenuModel.SettingControls(def);
        Assert.Equal(24, settings.Count);
        Assert.DoesNotContain(settings, c => ViaMenuModel.ActionOf(c) != null);
        var all = def.Menus.SelectMany(m => m.Controls).ToList();
        Assert.Equal(new[] { FirmwareAction.ClearSettings, FirmwareAction.Reboot, FirmwareAction.Bootloader }.OrderBy(a => a),
                     all.Select(ViaMenuModel.ActionOf).Where(a => a != null).Select(a => a!.Value).OrderBy(a => a));
    }

    [Fact]
    public void AGroupShowsOnlyWhatItsConditionsAllow()
    {
        var def = Alice();
        var underglow = def.Menus[0].Children.Single(c => c.Label == "Underglow");
        var off = new Dictionary<string, int> { ["id_qmk_rgblight_effect"] = 0 };
        var on = new Dictionary<string, int> { ["id_qmk_rgblight_effect"] = 2 };
        Assert.Equal(new[] { "Brightness", "Effect" }, ViaMenuModel.ControlsToShow(underglow, off).Select(c => c.Label));
        Assert.Equal(new[] { "Brightness", "Effect", "Color" }, ViaMenuModel.ControlsToShow(underglow, on).Select(c => c.Label));
    }

    [Fact]
    public void FirmwareActionsAreListedLastAndGentlestFirst()
    {
        var def = Alice();
        var firmware = def.Menus[1].Children.Single(c => c.Label == "Firmware");
        var shown = ViaMenuModel.ControlsToShow(firmware, new Dictionary<string, int>());
        Assert.Equal(new[] { FirmwareAction.Reboot, FirmwareAction.Bootloader, FirmwareAction.ClearSettings }, shown.Select(c => ViaMenuModel.ActionOf(c)!.Value));
    }

    [Fact]
    public void ControlsThatOthersDependOnAreKnown()
    {
        var deps = ViaMenuModel.Dependencies(Alice());
        Assert.Contains("id_qmk_rgblight_effect", deps);
        Assert.Contains("id_cp_socd_1_state", deps);
        Assert.DoesNotContain("id_cp_magic_nkro", deps);
    }

    [Fact]
    public void ErasingWarnsThatMacrosAreNotSaved()
    {
        var (title, message, button) = ViaMenuModel.Confirmation(FirmwareAction.ClearSettings);
        Assert.Contains("Erase", title);
        Assert.Contains("never saves macros", message);
        Assert.Equal("Erase settings", button);
    }

    [Fact]
    public void ColourPresetsAreValidWords()
    {
        Assert.All(ViaMenuModel.ColourPresets, p => Assert.InRange(p.Value, 0, 0xFFFF));
    }
}
