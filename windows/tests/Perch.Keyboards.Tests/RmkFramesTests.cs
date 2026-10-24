using Perch.Keyboards.Core;
using Xunit;

namespace Perch.Keyboards.Tests;

public class RmkLabelTests
{
    private static RmkKeyAction Read(string hex) => RmkCodec.Decode(RmkFixtures.Hex(hex))!;

    [Fact]
    public void TheContractsExamplesReadAsPeopleWouldSayThem()
    {
        Assert.Equal("Layer 1 (hold)", RmkLabels.Name(Read("020401")));
        Assert.Equal("MO 1", RmkLabels.Cap(Read("020401")).Main);
        Assert.Equal("Repeat key", RmkLabels.Name(Read("021201")));
        Assert.Equal("Repeat", RmkLabels.Cap(Read("021201")).Main);
        Assert.Equal("Tap dance 4", RmkLabels.Name(Read("0504")));
        Assert.Equal("TD 4", RmkLabels.Cap(Read("0504")).Main);
        Assert.Equal(KeyKind.TapDance, RmkLabels.Cap(Read("0504")).Kind);
        Assert.Equal("Universal: ,", RmkLabels.Name(RmkUniversalSymbols.ActionFor(RmkUniversalSymbols.Symbols[1])));
        Assert.Equal("Universal: х", RmkLabels.Name(RmkUniversalSymbols.ActionFor(RmkUniversalSymbols.RussianLetters[0])));
        Assert.Equal("Universal: Toggle English and Russian", RmkLabels.Name(RmkUniversalSymbols.ActionFor(RmkUniversalSymbols.Controls[0])));
    }

    [Fact]
    public void AKeyWithModifierIsDrawnLikeAChord()
    {
        var a = Read("02030401");
        var cap = RmkLabels.Cap(a);
        Assert.Equal("Ctrl+A", cap.Main);
        Assert.Equal(KeyKind.Wrapped, cap.Kind);
        Assert.Contains("Ctrl", RmkLabels.Name(a));
        Assert.Equal("⌃A", RmkLabels.Cap(a, KeyNaming.Mac).Main);
        Assert.Equal("Ctrl+RShift+A", RmkLabels.Cap(RmkKeyAction.Single(RmkAction.KeyWithMods(0x04, (byte)(RmkMods.LCtrl | RmkMods.RShift)))).Main);
    }

    [Fact]
    public void ATapHoldIsDrawnAsAModTapOrALayerTap()
    {
        var modTap = RmkKeyAction.TapHold(RmkAction.PressHid(0x04), RmkAction.Modifier(RmkMods.LShift));
        var cap = RmkLabels.Cap(modTap);
        Assert.Equal(("A", "Shift", KeyKind.ModTap), (cap.Main, cap.Sub, cap.Kind));
        Assert.Equal("Hold: Shift, tap: Letter A", RmkLabels.Name(modTap));
        var layerTap = RmkKeyAction.TapHold(RmkAction.PressHid(0x2C), RmkAction.Layer(RmkActionKind.LayerOn, 2));
        Assert.Equal(("Space", "L2", KeyKind.LayerTap), (RmkLabels.Cap(layerTap).Main, RmkLabels.Cap(layerTap).Sub, RmkLabels.Cap(layerTap).Kind));
        // Its own timing is said, without numbers on the one-liner.
        var timed = RmkKeyAction.TapHold(RmkAction.PressHid(0x04), RmkAction.Modifier(RmkMods.LShift), RmkProfile.Make(RmkMorseMode.PermissiveHold, 250, null).Bits);
        Assert.EndsWith("(own timing)", RmkLabels.Name(timed));
        Assert.Contains("hold after 250 ms", RmkLabels.Describe(timed));
        Assert.Contains("permissive hold", RmkLabels.Describe(timed));
        Assert.DoesNotContain("Timing", RmkLabels.Describe(modTap));
    }

    [Fact]
    public void UniversalSymbolsAreDrawnAsTheCharacterWithAUniversalNote()
    {
        var cap = RmkLabels.Cap(RmkUniversalSymbols.ActionFor(RmkUniversalSymbols.Symbols[0]));
        Assert.Equal((".", "Universal", KeyKind.Custom), (cap.Main, cap.Sub, cap.Kind));
        Assert.Equal(32, RmkUniversalSymbols.Symbols.Count);
        Assert.Equal(0x90, RmkUniversalSymbols.Symbols[0].Id);
        Assert.Equal(0xAF, RmkUniversalSymbols.Symbols[31].Id);
        Assert.Equal(new[] { "х", "б", "ю", "ъ" }, RmkUniversalSymbols.RussianLetters.Select(l => l.Glyph));
        Assert.Equal(new byte[] { 0xB0, 0xB1, 0xB2, 0xB3 }, RmkUniversalSymbols.RussianLetters.Select(l => l.Id));
        Assert.Equal(new byte[] { 0x80, 0x81, 0x82, 0x83, 0x84 }, RmkUniversalSymbols.Controls.Select(l => l.Id));
        Assert.Equal("User 5", RmkLabels.Cap(RmkKeyAction.Single(RmkAction.User(5))).Main);
        Assert.Equal("User action 5", RmkLabels.Name(RmkKeyAction.Single(RmkAction.User(5))));
        Assert.Equal(RmkUniversalSymbols.Symbols[1], RmkKeyAction.Single(RmkAction.User(0x91)).Universal);
        Assert.Null(RmkKeyAction.Single(RmkAction.User(0x20)).Universal);
    }

    [Fact]
    public void ModifiersAreSaidInWords()
    {
        Assert.Equal("Shift", RmkLabels.Words(RmkMods.LShift));
        Assert.Equal("Ctrl + Shift", RmkLabels.Words((byte)(RmkMods.LCtrl | RmkMods.LShift)));
        Assert.Equal("Right Alt", RmkLabels.Words(RmkMods.RAlt));
        Assert.Equal("Left Ctrl + Right Shift", RmkLabels.Words((byte)(RmkMods.LCtrl | RmkMods.RShift)));
        Assert.Equal("Command", RmkLabels.Words(RmkMods.LGui, KeyNaming.Mac));
        Assert.Equal("Win", RmkLabels.Words(RmkMods.LGui));
        Assert.Equal("no modifier", RmkLabels.Words(0));
        Assert.Equal("RShift", RmkLabels.ModsCap(RmkMods.RShift));
        Assert.Equal("", RmkLabels.ModsCap(0));
    }

    [Fact]
    public void KeysPerchAlreadyNamesShareTheirText()
    {
        Assert.Equal("Enter", RmkLabels.Cap(RmkKeyAction.Single(RmkAction.PressHid(0x28))).Main);
        Assert.Equal("F5", RmkLabels.Cap(RmkKeyAction.Single(RmkAction.PressHid(0x3E))).Main);
        Assert.Equal("Vol +", RmkLabels.Cap(RmkKeyAction.Single(RmkAction.Press(new RmkKey(RmkKeyKind.Consumer, 0xE9)))).Main);
        Assert.Equal("Volume up", RmkLabels.Name(RmkKeyAction.Single(RmkAction.Press(new RmkKey(RmkKeyKind.Consumer, 0xE9)))));
        Assert.Equal("Sleep", RmkLabels.Cap(RmkKeyAction.Single(RmkAction.Press(new RmkKey(RmkKeyKind.SystemControl, 0x82)))).Main);
        Assert.Equal("tap", RmkLabels.Cap(RmkKeyAction.Tap(RmkAction.PressHid(4))).Sub);
        Assert.EndsWith("(quick tap)", RmkLabels.Name(RmkKeyAction.Tap(RmkAction.PressHid(4))));
    }

    [Fact]
    public void BytesPerchCannotReadStayAsNative()
    {
        var cap = RmkLabels.CapFor(new byte[] { 0x06, 1, 2 });
        Assert.Equal(("Native", "3 B"), (cap.Main, cap.Sub));
        Assert.Equal("Native action, 3 bytes", RmkLabels.NameFor(new byte[] { 0x06, 1, 2 }));
        Assert.Contains("06 01 02", RmkLabels.DescribeFor(new byte[] { 0x06, 1, 2 }));
        Assert.Equal("MO 1", RmkLabels.CapFor(RmkFixtures.Hex("020401")).Main);
    }

    [Fact]
    public void RiskyKeyboardControlsAreFlagged()
    {
        RmkKeyAction Control(string name) => RmkKeyAction.Single(RmkAction.Control(Array.IndexOf(RmkTables.KeyboardControl, name)));
        Assert.True(RmkLabels.IsHazard(Control("Bootloader")));
        Assert.True(RmkLabels.IsHazard(Control("Reboot")));
        Assert.True(RmkLabels.IsHazard(Control("ClearEeprom")));
        Assert.False(RmkLabels.IsHazard(Control("ComboToggle")));
        Assert.False(RmkLabels.IsHazard(RmkKeyAction.Single(RmkAction.PressHid(4))));
        Assert.True(RmkLabels.IsHazard(RmkKeyAction.TapHold(RmkAction.PressHid(4), RmkAction.Control(0))));
    }
}

public class RmkFrameTests
{
    [Fact]
    public void TheKeyActionFramesAreEntropysBytes()
    {
        Assert.Equal(new byte[] { 0x08, 0xE8, 0x03, 1, 2, 3, 4 }, VialErgohaven.RequestKeyAction(2, 3, 4).Take(7));
        var set = VialErgohaven.RequestSetKeyAction(1, 5, 2, new byte[] { 0x02, 0x04, 0x01 });
        Assert.Equal(32, set.Length);
        Assert.Equal(new byte[] { 0x07, 0xE8, 0x03, 1, 1, 5, 2, 3, 0x02, 0x04, 0x01, 0 }, set.Take(12));
        Assert.Equal(new byte[] { 0x08, 0xE8, 0x04, 1, 0x34, 0x12 }, VialErgohaven.RequestKeyActionScan(0x1234).Take(6));
        Assert.Throws<ArgumentException>(() => VialErgohaven.RequestSetKeyAction(0, 0, 0, Array.Empty<byte>()));
        Assert.Throws<ArgumentException>(() => VialErgohaven.RequestSetKeyAction(0, 0, 0, new byte[25]));
        Assert.Equal(32, VialErgohaven.RequestSetKeyAction(0, 0, 0, new byte[24]).Length);
        Assert.Equal(24, VialErgohaven.MaxPayload);
    }

    [Fact]
    public void TheDynamicFramesAreEntropysBytes()
    {
        Assert.Equal(new byte[] { 0x08, 0xE8, 0x05, 1, 0, 7, 0 }, VialErgohaven.RequestDynamicAction(VialErgohaven.KindComboOutput, 7, 0).Take(7));
        Assert.Equal(new byte[] { 0x08, 0xE8, 0x05, 1, 1, 4, 3 }, VialErgohaven.RequestDynamicAction(VialErgohaven.KindMorse, 4, VialErgohaven.MorseTapHold).Take(7));
        Assert.Equal(new byte[] { 0x07, 0xE8, 0x05, 1, 1, 2, 1, 2, 0x05, 0x04 }, VialErgohaven.RequestSetDynamicAction(VialErgohaven.KindMorse, 2, VialErgohaven.MorseHold, new byte[] { 5, 4 }).Take(10));
        Assert.Equal(new byte[] { 0x08, 0xE8, 0x06, 1, 0x20, 0x00 }, VialErgohaven.RequestDynamicScan(32).Take(6));
        Assert.Equal((true, 5, 0), VialErgohaven.DynamicPosition(5, 32));
        Assert.Equal((false, 0, 0), VialErgohaven.DynamicPosition(32, 32));
        Assert.Equal((false, 2, 3), VialErgohaven.DynamicPosition(32 + 2 * 4 + 3, 32));
        Assert.Equal(32 + 2 * 4 + 3, VialErgohaven.DynamicFlatIndex(false, 2, 3, 32));
        Assert.Equal(5, VialErgohaven.DynamicFlatIndex(true, 5, 0, 32));
    }

    [Fact]
    public void TheComboLayerFramesAreEntropysBytes()
    {
        Assert.Equal(new byte[] { 0x08, 0xE8, 0x07, 1, 3 }, VialErgohaven.RequestComboLayer(3).Take(5));
        Assert.Equal(new byte[] { 0x07, 0xE8, 0x07, 1, 3, 1, 2 }, VialErgohaven.RequestSetComboLayer(3, 2).Take(7));
        Assert.Equal(new byte[] { 0x07, 0xE8, 0x07, 1, 3, 0, 0 }, VialErgohaven.RequestSetComboLayer(3, null).Take(7));
        var reply = new byte[32]; reply[0] = 8; reply[1] = 0xE8; reply[2] = 7; reply[3] = 1; reply[4] = 0; reply[5] = 1; reply[6] = 2; reply[7] = 3;
        Assert.Equal((true, (int?)2), VialErgohaven.ParseComboLayer(reply, 3));
        Assert.False(VialErgohaven.ParseComboLayer(reply, 4).Ok);          // another combo's answer
        reply[5] = 0;
        Assert.Equal((true, (int?)null), VialErgohaven.ParseComboLayer(reply, 3));
        reply[5] = 2;
        Assert.False(VialErgohaven.ParseComboLayer(reply, 3).Ok);          // a marker that is neither 0 nor 1
        reply[5] = 1; reply[4] = 3;
        Assert.False(VialErgohaven.ParseComboLayer(reply, 3).Ok);
        reply[4] = 0; reply[3] = 2;
        Assert.False(VialErgohaven.ParseComboLayer(reply, 3).Ok);          // another protocol version
        reply[3] = 1; reply[0] = 7;
        Assert.Equal((true, (int?)2), VialErgohaven.ParseComboLayer(reply, 3));   // a set may be answered with the command byte it was sent with
    }

    private static byte[] Reply(byte command, byte sub, byte status, byte[]? tail = null, int tailAt = 5)
    {
        var r = new byte[32];
        r[0] = command; r[1] = 0xE8; r[2] = sub; r[3] = 1; r[4] = status;
        tail?.CopyTo(r, tailAt);
        return r;
    }

    [Fact]
    public void AScanReplyIsReadAndTheEndAndAStaleAnswerAreTold()
    {
        var found = Reply(8, 4, 0, new byte[] { 0x0D, 0x00, 3, 2, 4, 1 });
        var scan = VialErgohaven.ParseScan(found, 5);
        Assert.NotNull(scan);
        Assert.Equal((false, 13), (scan!.Value.End, scan.Value.FlatIndex));
        Assert.Equal(new byte[] { 2, 4, 1 }, scan.Value.Payload);
        Assert.Equal((true, 0), (VialErgohaven.ParseScan(Reply(8, 4, 1), 5)!.Value.End, 0));
        // An answer for an earlier cursor (a late reply to an old question) is not an answer to this one.
        Assert.Null(VialErgohaven.ParseScan(found, 14));
        Assert.NotNull(VialErgohaven.ParseScan(found, 13));
        // Wrong sub-command, version, status, an empty payload, a payload longer than the packet.
        Assert.Null(VialErgohaven.ParseScan(Reply(8, 3, 0, new byte[] { 0, 0, 3, 2, 4, 1 })));
        var wrongVersion = Reply(8, 4, 0, new byte[] { 0x0D, 0, 3, 2, 4, 1 }); wrongVersion[3] = 2;
        Assert.Null(VialErgohaven.ParseScan(wrongVersion));
        Assert.Null(VialErgohaven.ParseScan(Reply(8, 4, 2, new byte[] { 0x0D, 0, 3, 2, 4, 1 })));
        Assert.Null(VialErgohaven.ParseScan(Reply(8, 4, 0, new byte[] { 0x0D, 0, 0 })));
        Assert.Null(VialErgohaven.ParseScan(Reply(8, 4, 0, new byte[] { 0x0D, 0, 30 })));
        Assert.Null(VialErgohaven.ParseScan(null));
        // The dynamic scan answers in the same layout.
        Assert.Equal(7, VialErgohaven.ParseScan(Reply(8, 6, 0, new byte[] { 7, 0, 1, 5 }), 0, VialErgohaven.SubDynamicScan)!.Value.FlatIndex);
    }

    [Fact]
    public void AGetReplyHasStatusLengthAndPayloadAndASetReplyHasAStatus()
    {
        Assert.Equal(new byte[] { 2, 4, 1 }, VialErgohaven.ParseKeyAction(Reply(8, 3, 0, new byte[] { 3, 2, 4, 1 })));
        Assert.Null(VialErgohaven.ParseKeyAction(Reply(8, 3, 3)));
        Assert.Equal(VialErgohaven.NativeStatus.InvalidPosition, VialErgohaven.GetStatus(Reply(8, 3, 3), VialErgohaven.SubKeyActionGet));
        Assert.Null(VialErgohaven.ParseKeyAction(Reply(8, 3, 0, new byte[] { 0 })));                       // an empty payload is no answer
        Assert.Equal(VialErgohaven.NativeStatus.Ok, VialErgohaven.ParseStatus(Reply(7, 3, 0), VialErgohaven.SubKeyActionGet));
        Assert.Equal(VialErgohaven.NativeStatus.InvalidPayload, VialErgohaven.ParseStatus(Reply(7, 3, 4), VialErgohaven.SubKeyActionGet));
        Assert.Equal(VialErgohaven.NativeStatus.Ok, VialErgohaven.ParseStatus(Reply(8, 3, 0), VialErgohaven.SubKeyActionGet));
        Assert.Null(VialErgohaven.ParseStatus(Reply(7, 5, 0), VialErgohaven.SubKeyActionGet));             // another sub-command
        Assert.Null(VialErgohaven.ParseStatus(new byte[32], VialErgohaven.SubKeyActionGet));
        Assert.Contains("did not accept", VialErgohaven.StatusText(4));
        Assert.Contains("position", VialErgohaven.StatusText(3));
        Assert.Contains("version", VialErgohaven.StatusText(2));
    }

    [Fact]
    public void ThePositionAndFlatIndexAgree()
    {
        Assert.Equal(8 * 6 * 2 + 3 * 6 + 5, VialErgohaven.FlatIndex(2, 3, 5, 8, 6));
        Assert.Equal((2, 3, 5), VialErgohaven.Position(VialErgohaven.FlatIndex(2, 3, 5, 8, 6), 8, 6));
    }
}

public class RmkCapabilityTests
{
    private static ErgohavenCapabilities Basic => ErgohavenCapabilities.KeyActions;

    [Fact]
    public void EachActionNeedsItsOwnBits()
    {
        Assert.Equal(Basic, RmkCapabilityRules.Required(RmkKeyAction.Single(RmkAction.PressHid(4))));
        Assert.Equal(Basic | ErgohavenCapabilities.UniversalSymbols, RmkCapabilityRules.Required(RmkUniversalSymbols.ActionFor(RmkUniversalSymbols.Symbols[3])));
        Assert.Equal(Basic | ErgohavenCapabilities.UniversalSymbols, RmkCapabilityRules.Required(RmkUniversalSymbols.ActionFor(RmkUniversalSymbols.Controls[2])));
        Assert.Equal(Basic | ErgohavenCapabilities.RussianLetters, RmkCapabilityRules.Required(RmkUniversalSymbols.ActionFor(RmkUniversalSymbols.RussianLetters[2])));
        Assert.Equal(Basic | ErgohavenCapabilities.RepeatKey, RmkCapabilityRules.Required(RmkKeyAction.Single(RmkAction.Special(RmkAction.SpecialRepeat))));
        Assert.Equal(Basic, RmkCapabilityRules.Required(RmkKeyAction.Single(RmkAction.Special(RmkAction.SpecialGraveEscape))));
        Assert.Equal(Basic | ErgohavenCapabilities.Morse, RmkCapabilityRules.Required(RmkKeyAction.Morse(2)));
        Assert.Equal(Basic | ErgohavenCapabilities.UniversalSymbols | ErgohavenCapabilities.RepeatKey,
            RmkCapabilityRules.Required(RmkKeyAction.TapHold(RmkAction.User(0x90), RmkAction.Special(RmkAction.SpecialRepeat))));
        Assert.Equal(Basic, RmkCapabilityRules.Required(RmkKeyAction.Single(RmkAction.User(5))));        // a user action Perch does not name needs only the basic bit
    }

    [Fact]
    public void AKeyboardWithoutABitIsNotOfferedWhatNeedsIt()
    {
        var velvet = (ErgohavenCapabilities)0x00FF;
        Assert.True(RmkCapabilityRules.Allows(velvet, RmkKeyAction.Morse(1)));
        Assert.True(RmkCapabilityRules.Allows(velvet, RmkUniversalSymbols.ActionFor(RmkUniversalSymbols.Symbols[0])));
        var older = ErgohavenCapabilities.KeyActions | ErgohavenCapabilities.UniversalSymbols;
        Assert.True(RmkCapabilityRules.Allows(older, RmkUniversalSymbols.ActionFor(RmkUniversalSymbols.Symbols[0])));
        Assert.False(RmkCapabilityRules.Allows(older, RmkUniversalSymbols.ActionFor(RmkUniversalSymbols.RussianLetters[0])));
        Assert.False(RmkCapabilityRules.Allows(older, RmkKeyAction.Single(RmkAction.Special(RmkAction.SpecialRepeat))));
        Assert.False(RmkCapabilityRules.Allows(older, RmkKeyAction.Morse(1)));
        Assert.False(RmkCapabilityRules.Allows(ErgohavenCapabilities.None, RmkKeyAction.Single(RmkAction.PressHid(4))));
        Assert.Equal(Basic | ErgohavenCapabilities.ComboOutput, RmkCapabilityRules.RequiredForDynamic(true, RmkKeyAction.Single(RmkAction.PressHid(4))));
        Assert.Equal(Basic | ErgohavenCapabilities.Morse, RmkCapabilityRules.RequiredForDynamic(false, RmkKeyAction.Single(RmkAction.PressHid(4))));
    }
}
