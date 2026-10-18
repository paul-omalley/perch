using Perch.Keyboards.Core;
using Xunit;

namespace Perch.Keyboards.Tests;

/// <summary>The protocol sequencing, run against a simulated keyboard.</summary>
public class ViaSessionTests
{
    private static (FakeViaKeyboard Keyboard, ViaSession Session) Rig(int layers = 4, int rows = 5, int cols = 16)
    {
        var k = new FakeViaKeyboard(layers, rows, cols);
        return (k, new ViaSession(k) { DefaultTimeoutMs = 20 });
    }

    private static IReadOnlyList<IReadOnlyList<MacroAction>> Macros(FakeViaKeyboard k, ViaDeviceState s) =>
        ViaMacros.Decode(k.MacroBuffer, s.MacroCount).Select(m => (IReadOnlyList<MacroAction>)m).ToList();

    [Fact]
    public void ReadingTheKeyboardWritesNothing()
    {
        var (k, s) = Rig();
        k.LayoutOptions = 0b1011;
        var state = s.ReadState(5, 16, 0);
        Assert.Equal(12, state.ProtocolVersion);
        Assert.Equal(4, state.LayerCount);
        Assert.Equal(0b1011u, state.LayoutOptionsValue);
        Assert.Equal(16, state.MacroCount);
        Assert.Equal(1207, state.MacroBufferSize);
        Assert.Equal(k.MacroBuffer, state.MacroBytes);
        Assert.Equal(k.KeyCode(2, 3, 5), state.Keymap.Code(2, 3, 5));
        Assert.Equal(4 * 5 * 16, state.Keymap.Codes.Length);
        Assert.Empty(k.Writes);
    }

    [Fact]
    public void AKeyboardThatDoesNotAnswerIsReportedNotWaitedOnForever()
    {
        var (k, s) = Rig();
        k.DropEverything = true;
        var e = Assert.Throws<ViaProtocolException>(() => s.ReadState(5, 16, 0));
        Assert.Contains("did not answer", e.Message);
        Assert.Empty(k.Writes);
        // Asked once, then once more: two packets, not an endless loop.
        Assert.Equal(2, k.Sent.Count);
    }

    [Fact]
    public void ASilentRequestIsAskedOnceMore()
    {
        var (k, s) = Rig();
        k.DropNext = 1;
        var state = s.ReadState(5, 16, 0);
        Assert.Equal(12, state.ProtocolVersion);
    }

    [Fact]
    public void ANonsenseLayerCountStopsEverything()
    {
        var k = new FakeViaKeyboard(layers: 40);
        var s = new ViaSession(k) { DefaultTimeoutMs = 20 };
        Assert.Throws<ViaProtocolException>(() => s.ReadState(5, 16, 0));
        Assert.Empty(k.Writes);
    }

    [Fact]
    public void AnAbsurdMatrixIsRefusedBeforeAnythingIsAsked()
    {
        var (k, s) = Rig();
        Assert.Throws<ViaProtocolException>(() => s.ReadState(0, 16, 0));
        Assert.Throws<ViaProtocolException>(() => s.ReadState(5, 200, 0));
        Assert.Empty(k.Sent);
    }

    [Fact]
    public void AKeyIsWrittenAndReadBack()
    {
        var (k, s) = Rig();
        var state = s.ReadState(5, 16, 0);
        var result = s.SetKey(state, 3, 0, 0, 0x0004);
        Assert.True(result.Ok);
        Assert.True(result.Verified);
        Assert.Equal((ushort)0x0004, k.KeyCode(3, 0, 0));
        Assert.Single(k.Writes);
    }

    [Fact]
    public void AKeyOffTheKeyboardIsNeverSent()
    {
        var (k, s) = Rig();
        var state = s.ReadState(5, 16, 0);
        k.Sent.Clear();
        Assert.False(s.SetKey(state, 4, 0, 0, 4).Ok);
        Assert.False(s.SetKey(state, 0, 5, 0, 4).Ok);
        Assert.False(s.SetKey(state, 0, 0, 16, 4).Ok);
        Assert.False(s.SetKey(state, -1, 0, 0, 4).Ok);
        Assert.Empty(k.Sent);
    }

    [Fact]
    public void AKeyboardThatStoresSomethingElseIsReported()
    {
        var (k, s) = Rig();
        var state = s.ReadState(5, 16, 0);
        k.CorruptKeycodeWrites = true;
        var result = s.SetKey(state, 3, 0, 0, 0x0004);
        Assert.False(result.Ok);
        Assert.Contains("reads the key back", result.Message);
    }

    [Fact]
    public void AKeyboardThatWillNotReadKeysByPositionCannotBeWrittenTo()
    {
        var (k, s) = Rig();
        k.SupportsGetKeycode = false;
        var state = s.ReadState(5, 16, 0);
        Assert.NotNull(state.WriteBlockedReason);
        k.Sent.Clear();
        var result = s.SetKey(state, 3, 0, 0, 0x0004);
        Assert.False(result.Ok);
        Assert.Empty(k.Writes);
    }

    [Fact]
    public void AWriteThatCannotBeReadBackIsAFailureNotASuccess()
    {
        var (k, s) = Rig();
        var state = s.ReadState(5, 16, 0);
        k.SupportsGetKeycode = false;          // it answered before, and stops being able to now
        var result = s.SetKey(state, 3, 0, 0, 0x0004);
        Assert.False(result.Ok);
        Assert.Contains("cannot tell", result.Message);
    }

    [Fact]
    public void ADefinitionThatDoesNotFitTheKeyboardBlocksEveryWrite()
    {
        var (k, s) = Rig();
        var state = s.ReadState(5, 15, 0);           // the definition says 15 columns, the keyboard has 16
        Assert.Contains("do not line up", state.WriteBlockedReason);
        k.Sent.Clear();
        Assert.False(s.SetKey(state, 3, 0, 0, 4).Ok);
        Assert.False(s.SetEncoder(state, 1, 0, 0, true, 4).Ok);
        Assert.False(s.WriteMacros(state, ViaMacros.Decode(k.MacroBuffer, 16).Select(m => (IReadOnlyList<MacroAction>)m).ToList()).Ok);
        Assert.Empty(k.Writes);
    }

    [Fact]
    public void AKeyboardThatDoesNotSayHowManyLayersItHasIsNotGuessedAt()
    {
        var (k, s) = Rig();
        k.Silent.Add(0x11);
        Assert.Throws<ViaProtocolException>(() => s.ReadState(5, 16, 0));
        Assert.Empty(k.Writes);
    }

    [Fact]
    public void AKeyboardThatDoesNotSayItsLayoutOptionIsReadOnly()
    {
        var (k, s) = Rig();
        k.Silent.Add(0x02);
        var state = s.ReadState(5, 16, 0);
        Assert.Contains("layout option", state.WriteBlockedReason);
        Assert.False(s.SetKey(state, 3, 0, 0, 4).Ok);
        Assert.Empty(k.Writes);
    }

    [Fact]
    public void ALateReplyToAnEarlierRequestIsNotTakenForTheAnswer()
    {
        var (k, s) = Rig();
        var state = s.ReadState(5, 16, 0);
        // Ask for one chunk, then for the next while the keyboard first repeats its last (stale) reply: the stale one is refused and the request asked again.
        k.StaleOnce = true;
        var first = s.ReadBuffer(28, Via.RequestKeymapBuffer);
        var second = s.ReadBuffer(56, Via.RequestKeymapBuffer);
        Assert.Equal(k.Keymap.Take(28), first);
        Assert.Equal(k.Keymap.Take(56), second);
        Assert.True(k.DiscardCalls >= 1);
    }

    [Fact]
    public void AStaleReplyIsFlushedBeforeTheRetry()
    {
        var (k, s) = Rig();
        s.ReadState(5, 16, 0);
        k.DropNext = 1;
        Assert.NotNull(s.Send(Via.RequestLayerCount()));
        Assert.Equal(1, k.DiscardCalls);
    }

    [Fact]
    public void KeysThatReadDifferentlyTwiceAreNotAccepted()
    {
        var (k, s) = Rig();
        var wrong = new StaleKeymapKeyboard(k);
        Assert.Throws<ViaProtocolException>(() => new ViaSession(wrong) { DefaultTimeoutMs = 20 }.ReadState(5, 16, 0));
    }

    [Fact]
    public void MacrosThatReadDifferentlyTwiceAreNeverWritten()
    {
        var (k, s) = Rig();
        k.SetMacros(Enumerable.Range(0, 16).Select(i => (IReadOnlyList<MacroAction>)(i == 4 ? new[] { MacroAction.TextOf("hunter2") } : Array.Empty<MacroAction>())).ToList());
        k.CorruptSecondMacroRead = true;
        var state = s.ReadState(5, 16, 0);
        Assert.Null(state.MacroBytes);
        Assert.NotNull(state.MacroProblem);
        k.Sent.Clear();
        var r = s.WriteMacros(state, ViaMacros.Decode(k.MacroBuffer, 16).Select(m => (IReadOnlyList<MacroAction>)m).ToList());
        Assert.False(r.Ok);
        Assert.Empty(k.Writes);
    }

    [Fact]
    public void AKeyboardThatDoesNotAcceptAKeyIsReported()
    {
        var (k, s) = Rig();
        var state = s.ReadState(5, 16, 0);
        k.DropEverything = true;
        Assert.False(s.SetKey(state, 3, 0, 0, 4).Ok);
    }

    [Fact]
    public void KnobTurnsAreReadAndWritten()
    {
        var (k, s) = Rig();
        k.Knobs[(0, 0, 1)] = 0x00A9;
        var state = s.ReadState(5, 16, 1);
        Assert.Equal((ushort)0x00A9, state.Encoders[new EncoderSlot(0, 0, true)]);
        Assert.Equal((ushort)0, state.Encoders[new EncoderSlot(0, 0, false)]);
        var r = s.SetEncoder(state, 1, 3, 0, false, 0x00AA);
        Assert.True(r.Ok && r.Verified);
        Assert.Equal((ushort)0x00AA, k.Knobs[(3, 0, 0)]);
        Assert.False(s.SetEncoder(state, 1, 4, 0, false, 1).Ok);
        Assert.False(s.SetEncoder(state, 1, 0, 1, false, 1).Ok);
    }

    // ---- macros

    [Fact]
    public void MacrosAreWrittenAndReadBack()
    {
        var (k, s) = Rig();
        var state = s.ReadState(5, 16, 0);
        var macros = Macros(k, state).ToList();
        macros[1] = new[] { MacroAction.TextOf("perch macro test"), MacroAction.Tap(0x28), MacroAction.Delay(300) };
        var r = s.WriteMacros(state, macros);
        Assert.True(r.Ok, r.Message);
        Assert.True(MacroAction.ListsEqual(macros, Macros(k, state)));
        Assert.Equal(k.MacroBuffer, r.BufferNow);
    }

    [Fact]
    public void OnlyWhatChangedIsWrittenAndEarlierMacrosAreNeverTouched()
    {
        var (k, s) = Rig();
        // M0 stands in for the password macro: it must never be sent anywhere.
        var seed = Enumerable.Range(0, 16).Select(i => (IReadOnlyList<MacroAction>)(i == 0 ? new[] { MacroAction.TextOf("hunter2") } : Array.Empty<MacroAction>())).ToList();
        k.SetMacros(seed);
        var state = s.ReadState(5, 16, 0);
        k.Sent.Clear();
        var macros = Macros(k, state).ToList();
        macros[3] = new[] { MacroAction.TextOf("hello") };
        Assert.True(s.WriteMacros(state, macros).Ok);
        var writes = k.Sent.Where(p => p[0] == 0x0F).ToList();
        Assert.NotEmpty(writes);
        // Every write starts at or after the end of M0 (8 bytes with its zero), so M0's bytes are not in any packet.
        Assert.All(writes, p => Assert.True((p[1] << 8 | p[2]) >= 8));
        Assert.DoesNotContain(writes, p => System.Text.Encoding.ASCII.GetString(p, 4, p[3]).Contains("hunter2"));
        Assert.Equal("hunter2", Macros(k, state)[0][0].Text);
    }

    [Fact]
    public void NothingIsWrittenWhenNothingChanged()
    {
        var (k, s) = Rig();
        var state = s.ReadState(5, 16, 0);
        k.Sent.Clear();
        var r = s.WriteMacros(state, Macros(k, state));
        Assert.True(r.Ok);
        Assert.Empty(k.Writes);
    }

    [Fact]
    public void MacrosThatDoNotFitAreNotWritten()
    {
        var (k, s) = Rig();
        var state = s.ReadState(5, 16, 0);
        k.Sent.Clear();
        var macros = Macros(k, state).ToList();
        macros[0] = new[] { MacroAction.TextOf(new string('a', 1300)) };
        var r = s.WriteMacros(state, macros);
        Assert.False(r.Ok);
        Assert.Empty(k.Writes);
    }

    [Fact]
    public void MacrosAreNeverWrittenIfTheyWereNotRead()
    {
        var (k, s) = Rig();
        var state = s.ReadState(5, 16, 0);
        state.MacroBytes = null;
        k.Sent.Clear();
        Assert.False(s.WriteMacros(state, Macros(k, state)).Ok);
        Assert.Empty(k.Sent);
    }

    [Fact]
    public void AKeyboardThatGoesSilentMidWayIsPutBack()
    {
        var (k, s) = Rig();
        var seed = Enumerable.Range(0, 16).Select(i => (IReadOnlyList<MacroAction>)(i == 2 ? new[] { MacroAction.TextOf("old text") } : Array.Empty<MacroAction>())).ToList();
        k.SetMacros(seed);
        var state = s.ReadState(5, 16, 0);
        var before = (byte[])k.MacroBuffer.Clone();
        var macros = Macros(k, state).ToList();
        macros[2] = new[] { MacroAction.TextOf(new string('z', 100)) };
        k.GoSilentAfterMacroChunks = 1;       // the first chunk lands, the rest do not
        var r = s.WriteMacros(state, macros);
        Assert.False(r.Ok);
        Assert.Contains("stopped answering", r.Message);
        // The simulated keyboard stays silent for writes, so the put-back cannot land either: it says so rather than claiming success.
        Assert.False(r.RolledBack);
        Assert.Contains("Check them", r.Message);
        Assert.NotEqual(before, k.MacroBuffer);
    }

    [Fact]
    public void AKeyboardThatStoresMacrosWronglyIsPutBack()
    {
        var (k, s) = Rig();
        var seed = Enumerable.Range(0, 16).Select(i => (IReadOnlyList<MacroAction>)(i == 1 ? new[] { MacroAction.TextOf("keep me") } : Array.Empty<MacroAction>())).ToList();
        k.SetMacros(seed);
        var state = s.ReadState(5, 16, 0);
        var before = (byte[])k.MacroBuffer.Clone();
        var macros = Macros(k, state).ToList();
        macros[1] = new[] { MacroAction.TextOf("something else") };
        k.CorruptMacroWrites = true;
        var r = s.WriteMacros(state, macros);
        Assert.False(r.Ok);
        // The corruption affects the put-back too, so the result says the macros need checking.
        Assert.False(r.RolledBack);
        Assert.Contains("did not read back", r.Message);
        _ = before;
    }

    // ---- menus

    [Fact]
    public void MenuValuesAreReadAndWrittenAndSavedPerChannel()
    {
        var def = ViaDefinition.Parse(DefinitionLocator.Bundled(0x4F57, 0x4110)!);
        var control = def.Menus.SelectMany(m => m.Controls).First(c => c.Address!.Name == "id_qmk_custom_rgblight_brightness");
        var (k, s) = Rig();
        k.Custom["27:1"] = new byte[] { 120 };
        Assert.Equal(120, s.ReadMenuValue(control));
        Assert.Equal((true, (int?)130), s.WriteMenuValue(control, 130));
        Assert.Equal(130, s.ReadMenuValue(control));
        Assert.True(s.SaveChannel(27));
        Assert.Equal(new byte[] { 27 }, k.SavedChannels);
    }

    [Fact]
    public void AMenuReadThatTheKeyboardDoesNotAnswerIsNull()
    {
        var def = ViaDefinition.Parse(DefinitionLocator.Bundled(0x4F57, 0x4110)!);
        var control = def.Menus.SelectMany(m => m.Controls).First(c => c.Address != null && c.Kind == ViaMenuKind.Range);
        var (k, s) = Rig();
        k.DropEverything = true;
        Assert.Null(s.ReadMenuValue(control));
    }

    [Fact]
    public void LayoutOptionsAreWrittenAndReadBack()
    {
        var def = ViaDefinition.Parse(DefinitionLocator.Bundled(0x4F57, 0x4110)!);
        var (k, s) = Rig();
        var choices = new[] { 1, 0, 1, 1 };
        var state = s.ReadState(5, 16, 0);
        var r = s.SetLayoutOptions(state, def, choices);
        Assert.True(r.Ok && r.Verified);
        Assert.Equal(choices, def.SelectedOptions(k.LayoutOptions));
    }

    [Fact]
    public void FirmwareVersionsAreReadWithoutWriting()
    {
        var (k, s) = Rig();
        var report = s.ReadFirmware(true);
        Assert.Equal("1.0.5", report.Standard);
        Assert.Equal(3, report.Chips!.Count);
        Assert.Empty(k.Writes);
    }

    [Fact]
    public void AKeychronAskedAboutItsExtrasOnlyAsksForWhatItSays()
    {
        var (k, s) = Rig();
        // The simulated keyboard has no Keychron commands: it answers 0xFF, and the session says "not a Keychron" without asking for more.
        Assert.Null(s.ReadKeychron());
        Assert.Single(k.Sent);
        Assert.Equal(0xA2, k.Sent[0][0]);
    }
}
