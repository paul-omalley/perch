using Perch.Keyboards.Core;
using Xunit;

namespace Perch.Keyboards.Tests;

public class RmkReportTests
{
    private static (string Text, FakeVialKeyboard Keyboard, ReadOnlyViaTransport Transport) Run(Action<FakeVialKeyboard>? setup = null)
    {
        var kb = new FakeVialKeyboard();
        var via = new FakeViaKeyboard(16, 8, 6);
        new ViaKeymap(16, 8, 6, VialFixtures.VelvetKeymap().SelectMany(l => l.SelectMany(r => r)).ToArray()).ToBytes().CopyTo(via.Keymap, 0);
        kb.ViaBackend = via;
        setup?.Invoke(kb);
        var transport = new ReadOnlyViaTransport(kb);
        var session = new ViaSession(transport) { DefaultTimeoutMs = 50 };
        var vial = new VialSession(session);
        var sb = new System.Text.StringBuilder();
        VialReport.Describe("e126:00be", "Velvet", vial.Probe()!, vial, session, s => sb.AppendLine(s));
        return (sb.ToString(), kb, transport);
    }

    [Fact]
    public void TheCheckListsTheNativeActionsItFindsByName()
    {
        var (text, kb, transport) = Run(k =>
        {
            k.NativeActions.Add((VialErgohaven.FlatIndex(1, 2, 3, 8, 6), RmkFixtures.Hex("021391")));          // Universal: ,
            k.NativeActions.Add((VialErgohaven.FlatIndex(0, 0, 0, 8, 6), RmkFixtures.Hex("04010004020200")));   // hold Shift, tap A
            k.NativeActions.Add((5, RmkFixtures.Hex("06")));                                                    // bytes Perch does not know
        });
        Assert.Contains("native key actions: 3", text);
        Assert.Contains("1, 2, 3: Universal: , (Single(User(145))) [021391]", text);
        Assert.Contains("0, 0, 0: Hold: Shift, tap: Letter A", text);
        Assert.Contains("0, 0, 5: not read by Perch [06]", text);
        Assert.Empty(kb.Writes);
        Assert.Equal(0, transport.Refused);
    }

    [Fact]
    public void TheCheckListsDynamicNativeActionsAndComboLayersAndStillOnlyReads()
    {
        var (text, kb, transport) = Run(k =>
        {
            k.DynamicActions[(0, 3, 0)] = RmkFixtures.Hex("021391");
            k.DynamicActions[(1, 2, 1)] = RmkFixtures.Hex("020401");
            k.ComboLayers[4] = 2;
        });
        Assert.Contains("native combo outputs and tap dance actions: 2", text);
        Assert.Contains("combo 3 output: Universal: ,", text);
        Assert.Contains("tap dance 2 hold: Layer 1 (hold)", text);
        Assert.Contains("combos limited to a layer: combo 4 on layer 2", text);
        Assert.Empty(kb.Writes);
        Assert.Equal(0, transport.Refused);
        Assert.Contains("writes refused by the check's own filter: 0", VialReport.Footer(transport));
    }

    [Fact]
    public void ANoneFoundReportSaysSo()
    {
        var (text, _, _) = Run();
        Assert.Contains("native key actions: 0", text);
        Assert.Contains("native combo outputs and tap dance actions: 0", text);
        Assert.Contains("combos limited to a layer: none", text);
    }

    [Fact]
    public void TheCheckSkipsWhatTheKeyboardDoesNotSupport()
    {
        var (text, kb, _) = Run(k => k.CapabilityReply = new byte[] { 0x08, 0xE8, 0x02, 0x01, 0x03, 0x00 });     // key actions and Universal Symbols only
        Assert.Contains("native key actions: 0", text);
        Assert.DoesNotContain("native combo outputs", text);
        Assert.DoesNotContain("combos limited", text);
        Assert.DoesNotContain(kb.Sent, p => p[0] == 0x08 && p[1] == 0xE8 && p[2] is 0x05 or 0x06 or 0x07);
    }
}

public class RmkSummaryTests
{
    [Fact]
    public void AComboSummaryNamesANativeOutput()
    {
        var combo = new VialCombo(0x04, 0x05, 0, 0, 0);
        Assert.Equal("A + B -> Universal: ,", VialDynamic.Summary(combo, null, f => f == 0 ? "Universal: ," : null));
        Assert.Equal("A + B -> none", VialDynamic.Summary(combo, null, _ => null));
        Assert.Equal("Empty", VialDynamic.Summary(new VialCombo(0, 0, 0, 0, 0), null, _ => null));
        Assert.Equal("A + B -> C", VialDynamic.Summary(new VialCombo(0x04, 0x05, 0, 0, 0x06), null, _ => null));
        Assert.Equal("A + B -> Layer 1 (hold)", VialDynamic.Summary(new VialCombo(0x04, 0x05, 0, 0, 0x06), null, f => "Layer 1 (hold)"));    // the native output wins
    }

    [Fact]
    public void ATapDanceSummaryMixesPlainAndNativeFields()
    {
        var td = new VialTapDance(0x04, 0, 0, 0, 0);
        Assert.Equal("tap A, hold Layer 1 (hold)", VialDynamic.Summary(td, null, f => f == 1 ? "Layer 1 (hold)" : null));
        Assert.Equal("tap A", VialDynamic.Summary(td, null, _ => null));
        Assert.Equal("Empty", VialDynamic.Summary(new VialTapDance(0, 0, 0, 0, 0), null, _ => null));
        Assert.Equal("tap then hold Universal: .", VialDynamic.Summary(new VialTapDance(0, 0, 0, 0, 0), null, f => f == 3 ? "Universal: ." : null));
        Assert.Equal("A then repeat -> B", VialDynamic.Summary(new VialAltRepeat(0x04, 0x05, 0, 8), null, _ => null));
    }
}

public class RmkPickerTests
{
    private static ErgohavenCapabilities Caps(params ErgohavenCapabilities[] c) => c.Aggregate(ErgohavenCapabilities.None, (a, b) => a | b);

    [Fact]
    public void TheVelvetGetsEveryPartOfTheNativeTab()
    {
        var s = RmkPicker.Sections((ErgohavenCapabilities)0x00FF, true, 32);
        foreach (var part in Enum.GetValues<RmkPickerSection>().Where(v => v != RmkPickerSection.None)) Assert.True(s.HasFlag(part), part.ToString());
        Assert.Equal(new[] { "Key with modifiers", "Tap and hold", "One-shot key", "Layer with modifiers", "Tap dance slot", "Bytes in hex" }, RmkPicker.BuilderKinds(s));
    }

    [Fact]
    public void WhatTheKeyboardDoesNotSupportIsNotShown()
    {
        var older = RmkPicker.Sections(Caps(ErgohavenCapabilities.KeyActions, ErgohavenCapabilities.UniversalSymbols), true, 32);
        Assert.True(older.HasFlag(RmkPickerSection.UniversalSymbols));
        Assert.True(older.HasFlag(RmkPickerSection.LayoutSwitches));
        Assert.False(older.HasFlag(RmkPickerSection.RussianLetters));
        Assert.False(older.HasFlag(RmkPickerSection.RepeatKey));
        Assert.False(older.HasFlag(RmkPickerSection.MorseReference));
        Assert.DoesNotContain("Tap dance slot", RmkPicker.BuilderKinds(older));

        var russianOnly = RmkPicker.Sections(Caps(ErgohavenCapabilities.KeyActions, ErgohavenCapabilities.RussianLetters), true, 0);
        Assert.True(russianOnly.HasFlag(RmkPickerSection.RussianLetters));
        Assert.False(russianOnly.HasFlag(RmkPickerSection.UniversalSymbols));

        Assert.Equal(RmkPickerSection.None, RmkPicker.Sections(ErgohavenCapabilities.UniversalSymbols, true, 32));             // no basic bit: no tab at all
        Assert.Equal(RmkPickerSection.None, RmkPicker.Sections(ErgohavenCapabilities.None));
    }

    [Fact]
    public void ATapDanceReferenceNeedsASlotAndIsNotOfferedInsideASlot()
    {
        var caps = (ErgohavenCapabilities)0x00FF;
        Assert.False(RmkPicker.Sections(caps, true, 0).HasFlag(RmkPickerSection.MorseReference));
        Assert.False(RmkPicker.Sections(caps, allowMorse: false, 32).HasFlag(RmkPickerSection.MorseReference));
    }

    [Fact]
    public void TheHalvesOfATapHoldOfferOnlyWhatTheKeyboardCanDo()
    {
        var all = RmkPicker.SubActionKinds((ErgohavenCapabilities)0x00FF);
        Assert.Contains("Universal symbol", all);
        Assert.Contains("Russian letter", all);
        Assert.Contains("Repeat key", all);
        var basic = RmkPicker.SubActionKinds(ErgohavenCapabilities.KeyActions);
        Assert.DoesNotContain("Universal symbol", basic);
        Assert.DoesNotContain("Russian letter", basic);
        Assert.DoesNotContain("Repeat key", basic);
        Assert.Contains("Key", basic);
        Assert.Equal("Nothing", basic[^1]);
    }
}

public class VelvetPickerGapTests
{
    [Fact]
    public void ATapDanceKeyIsOfferedForEachSlotTheKeyboardHas()
    {
        var groups = QmkKeycode.Groups(16, 32, null, KeyNaming.Windows, "This keyboard", tapDances: 32);
        var td = Assert.Single(groups, g => g.Title == "Tap dance");
        Assert.Equal(32, td.Items.Count);
        Assert.Equal((ushort)0x5700, td.Items[0].Code);
        Assert.Equal((ushort)0x571F, td.Items[31].Code);
        Assert.Equal("TD 31", QmkKeycode.Label(td.Items[31].Code).Main);
        Assert.DoesNotContain(QmkKeycode.Groups(16, 32), g => g.Title == "Tap dance");
    }

    [Fact]
    public void OneShotModifiersAreOfferedForEachHand()
    {
        var os = Assert.Single(QmkKeycode.Groups(4, 0), g => g.Title == "One-shot modifiers");
        Assert.Equal(8, os.Items.Count);
        Assert.Equal(new ushort[] { 0x52A1, 0x52A2, 0x52A4, 0x52A8, 0x52B1, 0x52B2, 0x52B4, 0x52B8 }, os.Items.Select(i => i.Code));
        foreach (var item in os.Items) Assert.Equal(item.Label, QmkKeycode.Label(item.Code).Main);
        Assert.Equal("OS Ctrl", os.Items[0].Label);
        Assert.Equal("OS RShift", os.Items[5].Label);
    }

    [Fact]
    public void ALayerTapKeyIsTheOneQmkBuilds()
    {
        Assert.Equal((ushort)0x4204, QmkKeycode.LayerTap(0x04, 2));
        Assert.Equal("A", QmkKeycode.Label(0x4204).Main);
        Assert.Equal("L2", QmkKeycode.Label(0x4204).Sub);
    }
}
