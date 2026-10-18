using Perch.Keyboards.Core;
using Xunit;

namespace Perch.Keyboards.Tests;

/// <summary>Tests for what an independent review found: hazards on loads, the Alice's Grave key, macro overlap, firmware actions by address, hostile definitions.</summary>
public class ReviewFixTests
{
    private static ViaDefinition Alice() => ViaDefinition.Parse(DefinitionLocator.Bundled(0x4F57, 0x4110)!);

    private static IReadOnlyList<IReadOnlyList<MacroAction>> Slots(int count, params (int Slot, string Text)[] filled) =>
        Enumerable.Range(0, count).Select(i => (IReadOnlyList<MacroAction>)(filled.Any(f => f.Slot == i) ? new[] { MacroAction.TextOf(filled.First(f => f.Slot == i).Text) } : Array.Empty<MacroAction>())).ToList();

    // ---- hazards and protected keys

    [Fact]
    public void DangerousCodesAreFoundInKeysAndInMacros()
    {
        Assert.Equal(new ushort[] { 0x7C00, 0x7C03 }, KeyGuards.HazardsIn(new ushort[] { 0x04, 0x7C03, 0x7C00, 0x7C00 }));
        Assert.Empty(KeyGuards.HazardsIn(new ushort[] { 0x04, 0x7C73 }));
        var macro = new[] { MacroAction.TextOf("x"), MacroAction.Tap(0x7C00), MacroAction.Delay(5) };
        Assert.Equal(new ushort[] { 0x7C00 }, KeyGuards.HazardsIn(macro));
        // The names VIA's layout files use for them read to the same codes, so a layout file cannot slip one in by name.
        Assert.Equal(new ushort[] { 0x7C00 }, KeyGuards.HazardsIn(ViaMacroText.Actions("{RESET}")!));
        Assert.Contains((ushort)0x7C03, KeyGuards.HazardsIn(new[] { ViaKeycodeNames.Code("QK_CLEAR_EEPROM")!.Value }));
    }

    [Fact]
    public void TheAlicesTopRightKeyIsProtected()
    {
        var def = Alice();
        var map = new ViaKeymap(4, 5, 16);
        var plain = KeyGuards.ProtectedKeys(0x4F57, 0x4110, def, new[] { 0, 0, 0, 0 }, map);
        Assert.Single(plain);
        Assert.Equal((0, 0, 15), plain.Single());
        var split = KeyGuards.ProtectedKeys(0x4F57, 0x4110, def, new[] { 1, 1, 1, 1 }, map);
        Assert.Single(split);
        Assert.Equal((0, 0, 15), split.Single());                      // the split backspace's right key, at the top right of the board
    }

    [Fact]
    public void AnyLayerZeroGraveKeyIsProtectedToo()
    {
        var def = Alice();
        var map = new ViaKeymap(4, 5, 16);
        map.Set(0x0035, 0, 3, 4);
        map.Set(0x0035, 1, 2, 2);              // another layer: not protected
        var set = KeyGuards.ProtectedKeys(0x4F57, 0x4110, def, new[] { 0, 0, 0, 0 }, map);
        Assert.Contains((0, 3, 4), set);
        Assert.DoesNotContain((1, 2, 2), set);
    }

    [Fact]
    public void OtherKeyboardsHaveNoProtectedKeys() =>
        Assert.Empty(KeyGuards.ProtectedKeys(0x3434, 0x08D0, Alice(), new[] { 0, 0, 0, 0 }, new ViaKeymap(4, 5, 16)));

    // ---- firmware actions by address

    private static ViaMenu Control(string json) => ViaDefinition.Parse(
        "{\"name\":\"T\",\"vendorProductId\":1,\"matrix\":{\"rows\":1,\"cols\":1},\"layouts\":{\"keys\":[]},\"menus\":[{\"label\":\"M\",\"content\":[{\"label\":\"G\",\"content\":[" + json + "]}]}]}")
        .Menus[0].Controls.Single();

    [Fact]
    public void AFirmwareActionIsRecognisedByWhereItLivesWhateverItIsCalled()
    {
        var erase = Control("{\"label\":\"Nice toggle\",\"type\":\"toggle\",\"content\":[\"id_something_else\",16,2]}");
        Assert.Equal(FirmwareAction.ClearSettings, ViaMenuModel.ActionOf(erase));
        Assert.Equal(FirmwareAction.Reboot, ViaMenuModel.ActionOf(Control("{\"label\":\"a\",\"type\":\"toggle\",\"content\":[\"x\",16,3]}")));
        Assert.Equal(FirmwareAction.Bootloader, ViaMenuModel.ActionOf(Control("{\"label\":\"a\",\"type\":\"toggle\",\"content\":[\"x\",16,1]}")));
        Assert.Null(ViaMenuModel.ActionOf(Control("{\"label\":\"a\",\"type\":\"toggle\",\"content\":[\"x\",16,7]}")));
        Assert.Null(ViaMenuModel.ActionOf(Control("{\"label\":\"a\",\"type\":\"toggle\",\"content\":[\"x\",17,2]}")));
    }

    [Fact]
    public void ASessionNeverReadsOrWritesAFirmwareActionAsASetting()
    {
        var k = new FakeViaKeyboard();
        var s = new ViaSession(k) { DefaultTimeoutMs = 20 };
        var erase = Control("{\"label\":\"Looks harmless\",\"type\":\"toggle\",\"content\":[\"id_harmless\",16,2]}");
        Assert.Null(s.ReadMenuValue(erase));
        Assert.False(s.WriteMenuValue(erase, 1).Ok);
        Assert.Empty(k.Sent);
        Assert.DoesNotContain(erase, ViaMenuModel.SettingControls(ViaDefinition.Parse(
            "{\"name\":\"T\",\"vendorProductId\":1,\"matrix\":{\"rows\":1,\"cols\":1},\"layouts\":{\"keys\":[]},\"menus\":[{\"label\":\"M\",\"content\":[{\"label\":\"G\",\"content\":[{\"label\":\"x\",\"type\":\"toggle\",\"content\":[\"id_harmless\",16,2]}]}]}]}")));
        // Only a control recognised as an action can be run as one.
        var plain = Control("{\"label\":\"a\",\"type\":\"toggle\",\"content\":[\"x\",30,1]}");
        Assert.False(s.RunFirmwareAction(plain));
        Assert.Empty(k.Sent);
        Assert.True(s.RunFirmwareAction(erase));
        Assert.Single(k.Writes);
    }

    // ---- hostile definitions

    private static string Definition(int rows, int cols, string keys, string extra = "") =>
        "{\"name\":\"T\",\"vendorProductId\":65537,\"matrix\":{\"rows\":" + rows + ",\"cols\":" + cols + "},\"layouts\":{\"keys\":[" + keys + "]}" + extra + "}";

    [Fact]
    public void ADefinitionBeyondTheLimitsIsRefusedWithAClearMessage()
    {
        var e = Assert.Throws<ViaDefinitionException>(() => ViaDefinition.Parse(Definition(33, 16, "")));
        Assert.Equal(ViaDefinitionProblem.TooLarge, e.Problem);
        Assert.Contains("bigger than any keyboard's", e.Message);
        Assert.Throws<ViaDefinitionException>(() => ViaDefinition.Parse(Definition(5, 65, "")));
        var many = string.Join(",", Enumerable.Range(0, 513).Select(i => $"{{\"row\":0,\"col\":0,\"x\":{i},\"y\":0}}"));
        Assert.Throws<ViaDefinitionException>(() => ViaDefinition.Parse(Definition(5, 16, many)));
        var knobs = string.Join(",", Enumerable.Range(0, 9).Select(i => $"{{\"row\":0,\"col\":{i},\"x\":{i},\"y\":0,\"ei\":{i}}}"));
        Assert.Throws<ViaDefinitionException>(() => ViaDefinition.Parse(Definition(5, 16, knobs)));
        Assert.NotNull(ViaDefinition.Parse(Definition(32, 64, "{\"row\":0,\"col\":0,\"x\":0,\"y\":0}")));
        Assert.NotNull(DefinitionLocator.Problem(System.Text.Encoding.UTF8.GetBytes(Definition(33, 16, "")), null, null));
    }

    [Fact]
    public void ADefinitionWithNoUsbIdsIsNotTakenOnTrust()
    {
        var json = System.Text.Encoding.UTF8.GetBytes("{\"name\":\"X\",\"matrix\":{\"rows\":1,\"cols\":1},\"layouts\":{\"keys\":[{\"row\":0,\"col\":0,\"x\":0,\"y\":0}]}}");
        Assert.True(DefinitionLocator.IsUnidentified(json));
        Assert.Contains("no USB ids", DefinitionLocator.Problem(json, 0x1234, 0x5678)!);
        Assert.Null(DefinitionLocator.Problem(json, 0x1234, 0x5678, confirmedUnidentified: true));
        var folder = Path.Combine(Path.GetTempPath(), "perch-defs-" + Guid.NewGuid().ToString("N"));
        try
        {
            Assert.Throws<InvalidDataException>(() => DefinitionLocator.Install(json, 0x1234, 0x5678, folder));
            DefinitionLocator.Install(json, 0x1234, 0x5678, folder, confirmedUnidentified: true);
            // Once confirmed it carries the ids, so it is found again as this keyboard's.
            var found = DefinitionLocator.Find(0x1234, 0x5678, new[] { folder });
            Assert.NotNull(found);
            Assert.Equal(0x1234, found!.Definition.VendorId);
            Assert.False(DefinitionLocator.IsUnidentified(found.Json));
            // A loose file with no ids dropped in by hand is not used.
            File.WriteAllBytes(Path.Combine(folder, "4321-8765.json"), json);
            Assert.Null(DefinitionLocator.Find(0x4321, 0x8765, new[] { folder }));
        }
        finally { if (Directory.Exists(folder)) Directory.Delete(folder, true); }
    }

    // ---- macro writes

    [Fact]
    public void ASaveOnlyWritesFromTheFirstChangedByteToTheLastOne()
    {
        var k = new FakeViaKeyboard();
        k.SetMacros(Slots(16, (0, "aaaa"), (4, "hunter2"), (5, "bbbb")));
        var s = new ViaSession(k) { DefaultTimeoutMs = 20 };
        var state = s.ReadState(5, 16, 0);
        k.Sent.Clear();
        // Same length: M0's four letters become four others. Nothing after them moves, so M4 is not written.
        var macros = Slots(16, (0, "zzzz"), (4, "hunter2"), (5, "bbbb")).ToList();
        var r = s.WriteMacros(state, macros);
        Assert.True(r.Ok, r.Message);
        var writes = k.Sent.Where(p => p[0] == 0x0F).ToList();
        Assert.Single(writes);
        Assert.Equal(4, writes[0][3]);                                  // four bytes, not the rest of the memory
        Assert.DoesNotContain(writes, p => System.Text.Encoding.ASCII.GetString(p, 4, p[3]).Contains("hunter2"));
    }

    [Fact]
    public void AnEditThatMovesLaterMacrosNamesTheOnesItRewrites()
    {
        var k = new FakeViaKeyboard();
        k.SetMacros(Slots(16, (0, "aaaa"), (4, "hunter2"), (5, "bbbb")));
        var state = new ViaSession(k) { DefaultTimeoutMs = 20 }.ReadState(5, 16, 0);
        var longer = Slots(16, (0, "aaaaaaaa"), (4, "hunter2"), (5, "bbbb"));       // M0 grows: everything after it moves
        var plan = ViaMacros.Plan(state.MacroBytes!, 16, state.MacroBufferSize, longer);
        Assert.Null(plan.Problem);
        Assert.Equal(new[] { 4, 5 }, plan.UneditedSlotsRewritten);
        Assert.Equal(4, plan.Start);
        // Edited slots are expected to be written and are not named; empty slots hold nothing to resend.
        var same = ViaMacros.Plan(state.MacroBytes!, 16, state.MacroBufferSize, Slots(16, (0, "zzzz"), (4, "hunter2"), (5, "bbbb")));
        Assert.Empty(same.UneditedSlotsRewritten);
        var later = ViaMacros.Plan(state.MacroBytes!, 16, state.MacroBufferSize, Slots(16, (0, "aaaa"), (4, "hunter2"), (5, "bbbbbbbb")));
        Assert.Empty(later.UneditedSlotsRewritten);                                   // M4 sits before the change
        var none = ViaMacros.Plan(state.MacroBytes!, 16, state.MacroBufferSize, Slots(16, (0, "aaaa"), (4, "hunter2"), (5, "bbbb")));
        Assert.True(none.NothingToWrite);
    }

    [Fact]
    public void ThePlanNeverCarriesMacroText()
    {
        var plan = ViaMacros.Plan(new byte[64], 4, 64, Slots(4, (0, "hunter2")));
        Assert.DoesNotContain("hunter2", plan.ToString());
        Assert.DoesNotContain("hunter2", string.Join(",", plan.UneditedSlotsRewritten));
    }
}

public class LoadAssessmentTests
{
    private static ViaDefinition Alice() => ViaDefinition.Parse(DefinitionLocator.Bundled(0x4F57, 0x4110)!);

    [Fact]
    public void ALoadThatWouldPutABootKeyOnIsFlaggedWhereverItComesFrom()
    {
        var map = new ViaKeymap(4, 5, 16);
        var keys = new[] { (3, 0, 0, (ushort)0x7C00) };
        Assert.Equal(new ushort[] { 0x7C00 }, KeyGuards.Assess(0x4F57, 0x4110, Alice(), new[] { 0, 0, 0, 0 }, map, keys, Array.Empty<ushort>(), Array.Empty<ushort>()).Hazards);
        // From a knob, or from a macro.
        Assert.Single(KeyGuards.Assess(0x4F57, 0x4110, Alice(), new[] { 0, 0, 0, 0 }, map, Array.Empty<(int, int, int, ushort)>(), new ushort[] { 0x7C03 }, Array.Empty<ushort>()).Hazards);
        Assert.Single(KeyGuards.Assess(0x4F57, 0x4110, Alice(), new[] { 0, 0, 0, 0 }, map, Array.Empty<(int, int, int, ushort)>(), Array.Empty<ushort>(), KeyGuards.HazardsIn(ViaMacroText.Actions("{KC_A}{RESET}")!)).Hazards);
        Assert.Empty(KeyGuards.Assess(0x4F57, 0x4110, Alice(), new[] { 0, 0, 0, 0 }, map, new[] { (3, 0, 0, (ushort)0x04) }, Array.Empty<ushort>(), Array.Empty<ushort>()).Hazards);
    }

    [Fact]
    public void ALoadThatTouchesTheGraveKeyNeedsTheTypedConfirmation()
    {
        var map = new ViaKeymap(4, 5, 16);
        var protectedKey = KeyGuards.ProtectedKeys(0x4F57, 0x4110, Alice(), new[] { 0, 0, 0, 0 }, map).Single();
        var onIt = new[] { (protectedKey.Layer, protectedKey.Row, protectedKey.Col, (ushort)0x2A) };      // Backspace over the Grave key
        var result = KeyGuards.Assess(0x4F57, 0x4110, Alice(), new[] { 0, 0, 0, 0 }, map, onIt, Array.Empty<ushort>(), Array.Empty<ushort>());
        Assert.Equal(new[] { protectedKey }, result.Protected);
        var elsewhere = KeyGuards.Assess(0x4F57, 0x4110, Alice(), new[] { 0, 0, 0, 0 }, map, new[] { (3, 0, 0, (ushort)0x04) }, Array.Empty<ushort>(), Array.Empty<ushort>());
        Assert.Empty(elsewhere.Protected);
        // The same load on another keyboard is not guarded.
        Assert.Empty(KeyGuards.Assess(0x3434, 0x08D0, Alice(), new[] { 0, 0, 0, 0 }, map, onIt, Array.Empty<ushort>(), Array.Empty<ushort>()).Protected);
    }
}
