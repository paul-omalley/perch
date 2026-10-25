using Perch.Keyboards.Core;
using Xunit;

namespace Perch.Keyboards.Tests;

/// <summary>Windows matching the Mac: Vial macros, the typing test's keyboard, the Shifted symbols group, typed bytes for a native action, and the Firmware page's reading.</summary>
public class KeyboardParityTests
{
    // ---- Vial macros (editable at protocol 4 and later, as on the Mac)

    [Theory]
    [InlineData(1, true)]
    [InlineData(3, true)]
    [InlineData(4, false)]
    [InlineData(6, false)]
    public void VialMacrosAreEditableFromProtocolFour(int protocol, bool blocked)
    {
        var why = Vial.MacroEditingBlock(protocol);
        Assert.Equal(blocked, why != null);
        if (blocked) Assert.Contains($"Vial protocol {protocol}", why);
    }

    private static (FakeViaKeyboard K, ViaSession S, ViaDeviceState State) Rig()
    {
        var k = new FakeViaKeyboard(4, 5, 16);
        var s = new ViaSession(k) { DefaultTimeoutMs = 20 };
        return (k, s, s.ReadState(5, 16, 0));
    }

    [Fact]
    public void AVialKeyboardOfAnOldProtocolShowsItsMacrosButNeverWritesThem()
    {
        var (k, s, state) = Rig();
        var macros = ViaMacros.Decode(k.MacroBuffer, state.MacroCount).Select(m => (IReadOnlyList<MacroAction>)m).ToList();
        macros[0] = new List<MacroAction> { MacroAction.TextOf("hi") };
        state.MacroEditBlock = Vial.MacroEditingBlock(3);
        k.Sent.Clear();
        var result = s.WriteMacros(state, macros);
        Assert.False(result.Ok);
        Assert.Contains("Vial protocol 3", result.Message);
        Assert.Empty(k.Writes);
        Assert.NotNull(state.MacroBytes);          // still read, so they can still be shown
    }

    [Fact]
    public void AVialKeyboardOfProtocolFourOrLaterWritesMacrosAndReadsThemBack()
    {
        var (k, s, state) = Rig();
        var macros = ViaMacros.Decode(k.MacroBuffer, state.MacroCount).Select(m => (IReadOnlyList<MacroAction>)m).ToList();
        // Keys above 0xFF use the 16-bit form that Vial's protocol 4 reads.
        macros[2] = new List<MacroAction> { MacroAction.TextOf("ok"), MacroAction.Tap(0x7C73), MacroAction.Delay(300) };
        state.MacroEditBlock = Vial.MacroEditingBlock(6);
        Assert.Null(state.MacroEditBlock);
        var result = s.WriteMacros(state, macros);
        Assert.True(result.Ok, result.Message);
        var back = ViaMacros.Decode(k.MacroBuffer, state.MacroCount);
        Assert.Equal(macros[2].ToList(), back[2]);
        // The 16-bit tap is "01 05 lo hi": checked against what Vial's own reader takes.
        Assert.Contains((byte)0x05, k.MacroBuffer);
    }

    [Fact]
    public void ALockedVialKeyboardRefusesMacrosToo()
    {
        var (k, s, state) = Rig();
        state.LockedReason = Vial.LockedMessage;
        var macros = ViaMacros.Decode(k.MacroBuffer, state.MacroCount).Select(m => (IReadOnlyList<MacroAction>)m).ToList();
        macros[0] = new List<MacroAction> { MacroAction.TextOf("x") };
        k.Sent.Clear();
        var r = s.WriteMacros(state, macros);
        Assert.False(r.Ok);
        Assert.Equal(Vial.LockedMessage, r.Message);
        Assert.Empty(k.Writes);
    }

    // ---- the typing test's on-screen keyboard

    [Fact]
    public void TheKeyUnderACharacterAndWhetherItNeedsShift()
    {
        Assert.Equal(('a', false), TypingKeyboardLayout.KeyFor('a'));
        Assert.Equal(('a', true), TypingKeyboardLayout.KeyFor('A'));
        Assert.Equal(('1', true), TypingKeyboardLayout.KeyFor('!'));
        Assert.Equal(('/', true), TypingKeyboardLayout.KeyFor('?'));
        Assert.Equal(('\'', true), TypingKeyboardLayout.KeyFor('"'));
        Assert.Equal((' ', false), TypingKeyboardLayout.KeyFor(' '));
        Assert.Equal(('3', false), TypingKeyboardLayout.KeyFor('3'));
        // Every character the test can ask for has a key on the drawing.
        var drawn = TypingKeyboardLayout.Rows.SelectMany(r => r).Append(' ').ToHashSet();
        foreach (var c in "abcXYZ019!@#$%^&*()_+{}|:\"<>?~-=[]\\;',./ `")
            Assert.Contains(TypingKeyboardLayout.KeyFor(c).Key, drawn);
    }

    [Fact]
    public void MissedKeysAreShadedInProportionToTheWorst()
    {
        var errors = new Dictionary<char, int> { ['e'] = 4, ['t'] = 1 };
        Assert.Equal(0, TypingKeyboardLayout.Shade(errors, 'a'));
        Assert.Equal(0.8, TypingKeyboardLayout.Shade(errors, 'e'), 3);
        Assert.True(TypingKeyboardLayout.Shade(errors, 't') < TypingKeyboardLayout.Shade(errors, 'e'));
        Assert.True(TypingKeyboardLayout.Shade(errors, 't') >= 0.25);
        Assert.Equal("SPACE".ToLowerInvariant(), TypingKeyboardLayout.Cap(' '));
        Assert.Equal("Q", TypingKeyboardLayout.Cap('q'));
    }

    [Fact]
    public void TheKeyboardIsShownByDefaultAndTheChoiceIsKept()
    {
        var store = new TypingStore();
        Assert.True(store.ShowKeyboard);
        store.ShowKeyboard = false;
        Assert.False(TypingStore.FromJson(store.ToJson()).ShowKeyboard);
        // A file written before the setting existed shows it.
        Assert.True(TypingStore.FromJson("""{"History":[],"Strokes":{},"Errors":{}}""").ShowKeyboard);
    }

    // ---- Shifted symbols

    [Fact]
    public void TheShiftedSymbolsGroupHoldsTheMacsTwentyOneKeys()
    {
        var group = Assert.Single(QmkKeycode.Groups(4, 0), g => g.Title == "Shifted symbols");
        Assert.Equal(21, group.Items.Count);
        Assert.Equal((ushort)0x021E, group.Items[0].Code);
        Assert.Equal("!", group.Items[0].Label);
        Assert.Contains(group.Items, i => i.Code == 0x0235 && i.Label == "~");
        Assert.Contains(group.Items, i => i.Code == 0x0234 && i.Label == "\"");
        foreach (var item in group.Items) Assert.Equal(KeyKind.Wrapped, QmkKeycode.Label(item.Code).Kind);
        // Searchable by what it types.
        Assert.Contains(QmkKeycode.Search(QmkKeycode.Groups(4, 0), "shift with").SelectMany(g => g.Items), i => i.Code == 0x021E);
        // It sits among the symbols, before the editing keys, as on the Mac.
        var titles = QmkKeycode.Groups(4, 0).Select(g => g.Title).ToList();
        Assert.True(titles.IndexOf("Numbers and symbols") < titles.IndexOf("Shifted symbols"));
        Assert.True(titles.IndexOf("Shifted symbols") < titles.IndexOf("Editing"));
    }

    // ---- bytes in hex for a native action

    [Fact]
    public void TypedBytesThatAreAKnownActionBecomeThatAction()
    {
        var bytes = RmkCodec.Encode(RmkKeyAction.Single(RmkAction.PressHid(0x04)));
        var (action, known, problem) = RmkPicker.ParseRaw(Convert.ToHexString(bytes));
        Assert.Null(problem);
        Assert.True(known);
        Assert.Equal(RmkKeyActionKind.Single, action!.Kind);
        Assert.Equal(bytes, RmkCodec.Encode(action));
    }

    [Fact]
    public void TypedBytesPerchCannotReadAreSentAsTheyAreAndAreNamedNative()
    {
        var (action, known, problem) = RmkPicker.ParseRaw("ff 01 02");
        Assert.Null(problem);
        Assert.False(known);
        Assert.Equal(RmkKeyActionKind.Raw, action!.Kind);
        Assert.Equal(new byte[] { 0xFF, 0x01, 0x02 }, RmkCodec.Encode(action));
        Assert.Equal("Native action, 3 bytes", RmkLabels.Name(action));
        Assert.Equal("Native", RmkLabels.Cap(action).Main);
        Assert.Contains("ff 01 02", RmkLabels.Describe(action));
        Assert.False(RmkLabels.IsHazard(action));
        // The keyboard must support native actions at all, and nothing more is demanded of it.
        Assert.Equal(ErgohavenCapabilities.KeyActions, RmkCapabilityRules.Required(action));
    }

    [Fact]
    public void TypedBytesAreCheckedBeforeTheyAreUsed()
    {
        Assert.Equal((null, false, null), RmkPicker.ParseRaw(""));
        Assert.Equal((null, false, null), RmkPicker.ParseRaw("   "));
        Assert.Equal("Whole bytes only: two hex digits each.", RmkPicker.ParseRaw("abc").Problem);
        var tooMany = RmkPicker.ParseRaw(new string('a', 2 * (VialErgohaven.MaxPayload + 1)));
        Assert.NotNull(tooMany.Problem);
        Assert.Null(tooMany.Action);
        // A known action that restarts the keyboard is still caught, because it is recognised, not raw.
        var boot = RmkCodec.Encode(RmkKeyAction.Single(RmkAction.Control(Array.IndexOf(RmkTables.KeyboardControl, "Bootloader"))));
        var (action, known, _) = RmkPicker.ParseRaw(Convert.ToHexString(boot));
        Assert.True(known);
        Assert.True(RmkLabels.IsHazard(action!));
        Assert.Contains(RmkPicker.RawKind, RmkPicker.BuilderKinds(RmkPickerSection.KeyWithModifiers));
        Assert.DoesNotContain(RmkPicker.RawKind, RmkPicker.BuilderKinds(RmkPickerSection.None));
    }

    // ---- the Firmware page's reading

    [Fact]
    public void KeychronReportsAVersionAndABuildDate()
    {
        var b = FirmwareBuild.ParseKeychron("v1.0.5 2024-11-09-03:43:17");
        Assert.Equal("1.0.5", b.Version);
        Assert.Equal(new DateTime(2024, 11, 9, 3, 43, 17, DateTimeKind.Utc), b.Date);
        var plain = FirmwareBuild.ParseKeychron("something else");
        Assert.Null(plain.Version);
        Assert.Null(plain.Date);
        Assert.Equal("something else", plain.Text);
        // A date that does not exist is not a date.
        Assert.Null(FirmwareBuild.ParseKeychron("v1.0.0 2024-13-45").Date);
    }

    [Fact]
    public void AFileCarriesItsBuildDateAndTheLatestPlausibleOneWins()
    {
        var image = System.Text.Encoding.ASCII.GetBytes("junk 2019-01-02-03:04:05 more 2024-11-09-10:47:01 and 1999-01-01-00:00:00 and 2024-02-30-99:99:99 end");
        Assert.Equal(new DateTime(2024, 11, 9, 10, 47, 1, DateTimeKind.Utc), FirmwareBuild.EmbeddedDate(image));
        Assert.Null(FirmwareBuild.EmbeddedDate(System.Text.Encoding.ASCII.GetBytes("no stamp here")));
        Assert.Equal(64, FirmwareBuild.Sha256Hex(image).Length);
    }

    [Fact]
    public void AFileIsComparedWithTheFirmwareOnTheKeyboardByBuildTime()
    {
        var installed = FirmwareBuild.ParseKeychron("v1.0.5 2024-11-09-03:43:17");
        Assert.Equal(FirmwareAge.Newer, FirmwareAges.Exact(new DateTime(2024, 12, 1, 0, 0, 0, DateTimeKind.Utc), installed));
        Assert.Equal(FirmwareAge.Older, FirmwareAges.Exact(new DateTime(2024, 1, 1, 0, 0, 0, DateTimeKind.Utc), installed));
        Assert.Equal(FirmwareAge.Same, FirmwareAges.Exact(new DateTime(2024, 11, 9, 3, 43, 40, DateTimeKind.Utc), installed));
        Assert.Equal(FirmwareAge.Unknown, FirmwareAges.Exact(null, installed));
        Assert.Equal(FirmwareAge.Unknown, FirmwareAges.Exact(DateTime.UtcNow, FirmwareBuild.ParseKeychron("v1.0.5")));
        Assert.Contains("downgrade", FirmwareAges.Describe(FirmwareAge.Older));
    }

    [Fact]
    public void TheVersionRuleForQwertyKeysUpdaterMatchesTheMacs()
    {
        Assert.True(FirmwareAges.AtLeast("1.0.5", 1, 0, 5));
        Assert.True(FirmwareAges.AtLeast("1.2.0", 1, 0, 5));
        Assert.False(FirmwareAges.AtLeast("1.0.4", 1, 0, 5));
        Assert.False(FirmwareAges.AtLeast("garbage", 1, 0, 5));
        Assert.False(FirmwareAges.AtLeast(null, 1, 0, 5));
    }

    [Fact]
    public void TheInstalledRowsSayWhatEachKindOfKeyboardReports()
    {
        var keychron = FirmwareText.Installed(FirmwareBuild.ParseKeychron("v1.0.5 2024-11-09-03:43:17"), "STM32L432xx", Keychron.Bootloader.Stm32, null, null);
        Assert.Contains(("Firmware", "v1.0.5"), keychron);
        Assert.Contains(("Built", "9 Nov 2024"), keychron);
        Assert.Contains(("Chip", "STM32L432xx, STM32 bootloader"), keychron);
        var alice = FirmwareText.Installed(null, null, Keychron.Bootloader.Unknown, new[] { "1.0.6", "1.0.6", "1.0.6" }, "1.0.6");
        Assert.Equal(("Firmware", "Host v1.0.6 · Left half v1.0.6 · Right half v1.0.6"), Assert.Single(alice));
        var plain = FirmwareText.Installed(null, null, Keychron.Bootloader.Unknown, null, "1.2.3");
        Assert.Equal(("Firmware", "v1.2.3"), Assert.Single(plain));
        Assert.Equal(("Firmware", "The keyboard does not report a version"), Assert.Single(FirmwareText.Installed(null, null, Keychron.Bootloader.Unknown, null, null)));
    }
}
